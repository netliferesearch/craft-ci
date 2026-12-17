#!/usr/bin/env bash
# Runs scripts/snapshot.sh end to end against real databases in docker, once per engine (mysql:8.0,
# mariadb:11.4): a seeded source with a SELECT-only user, a scratch container started the way the
# snapshot workflow starts it (--port=3307), clients through `docker exec`, and the upload shimmed.
# SKIPS (and passes) when docker is unavailable or an image cannot start.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SCRIPT="$ROOT/scripts/snapshot.sh"
FIX="$ROOT/tests/fixtures"
NET=craftci-snap-$$
SRC=craftci-snap-src-$$
SCR=craftci-snap-scr-$$

cleanup() {
  docker rm -f "$SRC" "$SCR" > /dev/null 2>&1
  docker network rm "$NET" > /dev/null 2>&1
  return 0
}
trap cleanup EXIT

skip() { echo "SKIP: snapshot-engines.test.sh: $1"; exit 0; }

command -v docker > /dev/null 2>&1 || skip "docker is not installed"
docker info > /dev/null 2>&1 || skip "docker daemon is not reachable"

# client, env for an empty root password, per engine
client_for() { case "$1" in mysql) echo mysql ;; mariadb) echo mariadb ;; esac; }
empty_root_env() { case "$1" in mysql) echo MYSQL_ALLOW_EMPTY_PASSWORD=yes ;; mariadb) echo MARIADB_ALLOW_EMPTY_ROOT_PASSWORD=1 ;; esac; }

wait_ready() { # container client port
  local _
  for _ in $(seq 1 90); do
    # A real query over TCP: the entrypoint's temporary server answers ping before the final one is up.
    docker exec "$1" "$2" --protocol=TCP -h127.0.0.1 -P"$3" -uroot -e 'SELECT 1' > /dev/null 2>&1 && return 0
    sleep 2
  done
  return 1
}

# Starts source and scratch for one engine and seeds the source. Returns non-zero to skip.
start_engine() { # type version
  local type="$1" image="$1:$2" client env
  client="$(client_for "$type")"; env="$(empty_root_env "$type")"
  cleanup
  docker network create "$NET" > /dev/null || return 1
  docker run -d --name "$SRC" --network "$NET" -e "$env" "$image" > /dev/null 2>&1 || return 1
  docker run -d --name "$SCR" --network "$NET" -e "$env" "$image" --port=3307 > /dev/null 2>&1 || return 1
  wait_ready "$SRC" "$client" 3306 && wait_ready "$SCR" "$client" 3307 || return 1
  docker exec -i "$SRC" "$client" -uroot -e \
    "CREATE DATABASE site; CREATE USER 'snap'@'%' IDENTIFIED BY 'pw'; GRANT SELECT ON site.* TO 'snap'@'%';"
  docker exec -i "$SRC" "$client" -uroot site < "$FIX/scrub-base.sql"
}

run_snapshot() { # type
  T="$(mktemp -d)"; mkdir -p "$T/bin" "$T/upload"
  # aws s3 cp <file> <s3 url> ...: keep the file under its s3 basename
  printf '#!/usr/bin/env bash\ncp "$3" "%s/$(basename "$4")"\n' "$T/upload" > "$T/bin/aws"
  chmod +x "$T/bin/aws"
  CODE=0
  env PATH="$T/bin:$PATH" DATABASE_TYPE="$1" SCRATCH_CONTAINER="$SCR" SLUG=t DB_HOST="$SRC" DB_NAME=site \
    DB_USER=snap DB_PASSWORD=pw DO_SPACES_BUCKET=b DO_SPACES_REGION=r \
    bash "$SCRIPT" > "$T/out" 2>&1 < /dev/null || CODE=$?
}

assert_snapshot() {
  assert_eq 0 "$CODE" "snapshot exit ($(tail -5 "$T/out" | tr '\n' ' '))"
  local sql; sql="$(gunzip -c "$T/upload/latest.sql.gz" 2>/dev/null)"
  printf '%s' "$sql" | grep -q 'CREATE TABLE `users`'; assert_eq 0 $? "dump has the users table"
  printf '%s' "$sql" | grep -q 'user1@example.test'; assert_eq 0 $? "users scrubbed"
  printf '%s' "$sql" | grep -q 'real@client.no'; assert_eq 1 $? "real address gone"
}

engine_test() { # type version
  if ! start_engine "$1" "$2"; then echo "  SKIP [$CURRENT] cannot start $1:$2"; return 0; fi
  run_snapshot "$1"
  assert_snapshot
}

test_mysql_end_to_end() { engine_test mysql 8.0; }

test_mariadb_end_to_end() { engine_test mariadb 11.4; }

run_tests
