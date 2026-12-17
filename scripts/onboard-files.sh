#!/usr/bin/env bash
# Compare (or with --write, fix) a site checkout's fleet files: .netlife/fleet.json and the workflow callers.
# Usage: onboard-files.sh <checkout-dir> [--host forge|servebolt|cloud] [--slug S] [--develop B|none] [--write]
# Prints one line per check: "ok|diff|todo|note <check>: <detail>", then a last line "host=<host> backup=<yes|no>".
# A note never changes the exit code.
# Exit 0: nothing to do. Exit 1: some check is diff or todo. Exit 2: usage error or host not determinable.
# --write fixes the diffs this script owns (files), never commits, and reports them as "ok ... (written)".
# The manifest is only created when absent, never rewritten. GITHUB_REPOSITORY names the repo for the default slug.
set -euo pipefail

SCHEMA_URL="https://raw.githubusercontent.com/netliferesearch/craft-ci/v1/fleet.schema.json"
EXAMPLES="$(cd "$(dirname "$0")/../examples" && pwd)"
MANIFEST_SH="$(cd "$(dirname "$0")" && pwd)/manifest.sh"

usage() { echo "usage: onboard-files.sh <checkout-dir> [--host forge|servebolt|cloud] [--slug S] [--develop B|none] [--write]" >&2; exit 2; }

dir="" host="" slug="" develop="" write=0
while [ $# -gt 0 ]; do
  case "$1" in
    --host) [ $# -ge 2 ] || usage; host="$2"; shift 2 ;;
    --slug) [ $# -ge 2 ] || usage; slug="$2"; shift 2 ;;
    --develop) [ $# -ge 2 ] || usage; develop="$2"; shift 2 ;;
    --write) write=1; shift ;;
    -*) usage ;;
    *) [ -z "$dir" ] || usage; dir="$1"; shift ;;
  esac
done
[ -n "$dir" ] && [ -d "$dir" ] || usage
case "$host" in ""|forge|servebolt|cloud) ;; *) echo "onboard-files: --host must be forge, servebolt or cloud" >&2; exit 2 ;; esac
cd "$dir"

if [ -z "$host" ]; then
  if [ -f craft-cloud.yaml ]; then
    host=cloud
  else
    echo "onboard-files: cannot tell the host (no craft-cloud.yaml); pass --host forge|servebolt|cloud" >&2
    exit 2
  fi
fi
backup=no
[ -f .github/workflows/backup-database.yml ] && backup=yes

status=0
report() { # state name detail
  echo "$1 $2: $3"
  case "$1" in diff|todo) status=1 ;; esac
}

# Callers: byte-compare with the example, copy it over with --write.
check_caller() { # name example-file
  local name="$1" example="$EXAMPLES/$2" target=".github/workflows/$1.yml"
  if [ -f "$target" ] && cmp -s "$example" "$target"; then
    report ok "caller $name" "matches examples/$2"
  elif [ "$write" = 1 ]; then
    mkdir -p .github/workflows && cp "$example" "$target"
    report ok "caller $name" "matches examples/$2 (written)"
  elif [ -f "$target" ]; then
    report diff "caller $name" "differs from examples/$2"
  else
    report diff "caller $name" "missing, expected examples/$2"
  fi
}

# Manifest
repo_slug() {
  local repo="${GITHUB_REPOSITORY:-}"
  printf '%s' "${repo#*/}" | tr 'A-Z' 'a-z' | tr -cd 'a-z0-9' | cut -c1-12
}
mpath=.netlife/fleet.json

# Resolve the manifest with manifest.sh and compare it with --slug/--develop. Prints "ok <detail>" or "diff <reason>".
manifest_verdict() {
  local err_file out code=0 got_slug got_develop want_develop problems=""
  err_file="$(mktemp)"
  out="$(bash "$MANIFEST_SH" "$mpath" 2>"$err_file")" || code=$?
  if [ "$code" -ne 0 ]; then
    echo "diff manifest.sh exited $code: $(tr '\n' ' ' < "$err_file")"
    rm -f "$err_file"; return
  fi
  rm -f "$err_file"
  got_slug="$(printf '%s\n' "$out" | grep '^SLUG=' | cut -d= -f2-)"
  got_develop="$(printf '%s\n' "$out" | grep '^BRANCH_DEVELOP=' | cut -d= -f2-)"
  want_develop="$develop"; [ "$develop" = none ] && want_develop=""
  if [ -n "$slug" ] && [ "$slug" != "$got_slug" ]; then problems="slug is '$got_slug', expected '$slug'"; fi
  if [ -n "$develop" ] && [ "$want_develop" != "$got_develop" ]; then
    problems="${problems:+$problems; }develop is '${got_develop:-none}', expected '$develop'"
  fi
  if [ -n "$problems" ]; then echo "diff $problems"; else echo "ok valid (slug $got_slug)"; fi
}

report_manifest() { # suffix
  local verdict; verdict="$(manifest_verdict)"
  report "${verdict%% *}" manifest "${verdict#* }$1"
}

if [ -f "$mpath" ]; then
  report_manifest ""
elif [ "$write" = 1 ]; then
  # A named develop branch is written only when it differs from what the origin probe resolves.
  named=""
  if [ -n "$develop" ] && [ "$develop" != none ]; then
    probed=""
    if git ls-remote --exit-code --heads origin develop >/dev/null 2>&1; then probed=develop; fi
    [ "$develop" != "$probed" ] && named="$develop"
  fi
  mkdir -p .netlife
  jq -n --arg schema "$SCHEMA_URL" --arg slug "$slug" --arg default "$(repo_slug)" --arg develop "$develop" --arg named "$named" '
    {"$schema": $schema}
    + (if $slug != "" and $slug != $default then {slug: $slug} else {} end)
    + (if $develop == "none" then {branches: {develop: null}}
       elif $named != "" then {branches: {develop: $named}} else {} end)' > "$mpath"
  report_manifest " (written)"
else
  report diff manifest "$mpath is missing"
fi

# Callers
if [ "$host" = cloud ]; then verify_example=verify-cloud.yml; else verify_example=verify.yml; fi
if [ "$host" = cloud ] && [ "$backup" = yes ]; then snapshot_example=snapshot-cloud-backup.yml; else snapshot_example=snapshot.yml; fi
check_caller verify "$verify_example"
check_caller snapshot "$snapshot_example"
check_caller backmerge backmerge.yml

# ddev database must match production's engine from the manifest's database block, default MySQL 8.0
# (todo, never written). An unreadable manifest falls back to the default; the manifest line reports it.
want_type=mysql want_version=8.0
if [ -f "$mpath" ] && resolved="$(MANIFEST_NO_REMOTE=1 bash "$MANIFEST_SH" "$mpath" 2>/dev/null)"; then
  want_type="$(printf '%s\n' "$resolved" | sed -n 's/^DATABASE_TYPE=//p')"
  want_version="$(printf '%s\n' "$resolved" | sed -n 's/^DATABASE_VERSION=//p')"
fi
if [ ! -f .ddev/config.yaml ]; then
  report todo "ddev database" "no .ddev/config.yaml; set up ddev with database type $want_type, version $want_version"
else
  db="$(awk '
    /^database:/ { in_db = 1; next }
    in_db && /^[^ \t#]/ { in_db = 0 }
    in_db && /^[ \t]+type:/ { t = $2; gsub(/["\047]/, "", t) }
    in_db && /^[ \t]+version:/ { v = $2; gsub(/["\047]/, "", v) }
    END { print t " " v }' .ddev/config.yaml)"
  if [ "$db" = "$want_type $want_version" ]; then
    report ok "ddev database" "$db"
  else
    report todo "ddev database" "database is '${db# }', expected type: $want_type and version: \"$want_version\" in .ddev/config.yaml (from $mpath)"
  fi
fi

# Previews are built on the MySQL preview server, so a MariaDB site cannot have them.
if [ "$want_type" = mariadb ] && jq -e 'has("preview")' "$mpath" >/dev/null 2>&1; then
  report todo "preview database" "previews run on the MySQL preview server; remove the preview block or provision a MariaDB preview server"
fi

# composer.json must name the PHP version in require (todo, never written). Renovate reads the site's
# PHP from require.php only, and uses it to skip releases the site cannot install.
if [ ! -f composer.json ]; then
  report todo "php requirement" "no composer.json"
else
  req_php="$(jq -r '.require.php // empty' composer.json 2>/dev/null || true)"
  plat_php="$(jq -r '.config.platform.php // empty' composer.json 2>/dev/null || true)"
  want=""
  [[ "$plat_php" =~ ^([0-9]+\.[0-9]+) ]] && want="^${BASH_REMATCH[1]}"
  if [ -z "$req_php" ]; then
    report todo "php requirement" "add \"php\": \"${want:-^<major.minor>}\" to require in composer.json; without it Renovate proposes releases the site's PHP cannot install"
  elif [ -n "$want" ] && [ "$req_php" != "$want" ]; then
    report todo "php requirement" "require.php is '$req_php' but config.platform.php is '$plat_php'; expected \"$want\""
  else
    report ok "php requirement" "$req_php"
  fi
fi

# scrub
if [ -f .netlife/scrub.sql ]; then
  report ok scrub ".netlife/scrub.sql present"
else
  report todo scrub "write and review .netlife/scrub.sql before merging (the snapshot runs without it)"
fi

# legacy preview config
if [ -f .craft-preview.json ]; then
  if [ "$write" = 1 ]; then
    rm -f .craft-preview.json
    report ok "legacy preview config" ".craft-preview.json removed (written)"
  else
    report diff "legacy preview config" ".craft-preview.json is obsolete, delete it"
  fi
else
  report ok "legacy preview config" "none"
fi

# preview caller: craft-preview's own caller, not written here (it lives in netliferesearch/craft-preview).
# Required only when the manifest has a preview block; a site without one has no previews.
if [ -f .github/workflows/preview.yml ]; then
  report ok "preview caller" ".github/workflows/preview.yml present"
elif ! jq -e 'has("preview")' "$mpath" >/dev/null 2>&1; then
  report note "preview caller" "no preview block in $mpath, previews not set up"
else
  report todo "preview caller" "no .github/workflows/preview.yml; copy examples/client-repo/.github/workflows/preview.yml from netliferesearch/craft-preview"
fi

echo "host=$host backup=$backup"
exit "$status"
