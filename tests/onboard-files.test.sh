#!/usr/bin/env bash
# Tests for scripts/onboard-files.sh: compare or write a site's manifest and workflow callers.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SCRIPT="$ROOT/scripts/onboard-files.sh"
SCHEMA_URL="https://raw.githubusercontent.com/netliferesearch/craft-ci/v1/fleet.schema.json"
export GITHUB_REPOSITORY="Feedsystem/NCH"

put() { mkdir -p "$(dirname "$T/work/$1")"; printf '%s' "$2" > "$T/work/$1"; } # path content
callers() { # verify-example snapshot-example
  mkdir -p "$T/work/.github/workflows"
  cp "$ROOT/examples/$1" "$T/work/.github/workflows/verify.yml"
  cp "$ROOT/examples/$2" "$T/work/.github/workflows/snapshot.yml"
  cp "$ROOT/examples/backmerge.yml" "$T/work/.github/workflows/backmerge.yml"
  printf 'name: Craft preview\n' > "$T/work/.github/workflows/preview.yml"
}
ddev_mysql() { put .ddev/config.yaml $'name: nch\ndatabase:\n  type: mysql\n  version: "8.0"\n'; }
nch_site() {
  make_repo
  put .netlife/fleet.json '{"$schema":"'"$SCHEMA_URL"'","slug":"nch","verify":{"ignoreLogPattern":"ImageTransformException"},"preview":{"phpVersion":"php82"}}'
  callers verify.yml snapshot.yml
  ddev_mysql
  put .netlife/scrub.sql 'select 1;'
  put composer.json '{"require":{"php":"^8.2"},"config":{"platform":{"php":"8.2"}}}'
}
last_line() { tail -1 "$T/out"; }

test_nch_shape_is_clean() {
  nch_site
  run_in_work "$SCRIPT" "$T/work" --host forge
  assert_eq 0 "$CODE" "exit code"
  assert_eq 0 "$(grep -cv '^ok \|^host=' "$T/out")" "only ok lines"
  assert_eq "host=forge backup=no" "$(last_line)" "last line"
}

test_existing_manifest_kept() {
  nch_site
  cp "$T/work/.netlife/fleet.json" "$T/before.json"
  run_in_work "$SCRIPT" "$T/work" --host forge --write
  assert_eq 0 "$CODE" "exit code"
  cmp -s "$T/before.json" "$T/work/.netlife/fleet.json"; assert_eq 0 $? "manifest unchanged"
}

test_cloud_with_backup_writes_cloud_callers() {
  make_repo
  put craft-cloud.yaml 'x: 1'; put .github/workflows/backup-database.yml 'name: b'
  run_in_work "$SCRIPT" "$T/work" --write
  cmp -s "$ROOT/examples/verify-cloud.yml" "$T/work/.github/workflows/verify.yml"; assert_eq 0 $? "verify caller"
  cmp -s "$ROOT/examples/snapshot-cloud-backup.yml" "$T/work/.github/workflows/snapshot.yml"; assert_eq 0 $? "snapshot caller"
  assert_eq "$(jq -nS --arg s "$SCHEMA_URL" '{"$schema":$s}')" "$(jq -S . "$T/work/.netlife/fleet.json")" "manifest"
  assert_eq "host=cloud backup=yes" "$(last_line)" "last line"
}

test_cloud_without_backup() {
  make_repo; put craft-cloud.yaml 'x: 1'
  run_in_work "$SCRIPT" "$T/work" --write
  cmp -s "$ROOT/examples/snapshot.yml" "$T/work/.github/workflows/snapshot.yml"; assert_eq 0 $? "snapshot caller"
  assert_eq "host=cloud backup=no" "$(last_line)" "last line"
}

test_host_required_without_cloud_file() {
  make_repo
  run_in_work "$SCRIPT" "$T/work"
  assert_eq 2 "$CODE" "exit code"
  assert_eq 1 "$(grep -c -- '--host' "$T/out")" "stderr names --host"
}

test_mariadb_is_todo() {
  nch_site
  put .ddev/config.yaml $'database:\n  type: mariadb\n  version: "10.11"\n'
  cp "$T/work/.ddev/config.yaml" "$T/before.yaml"
  run_in_work "$SCRIPT" "$T/work" --host forge --write
  assert_eq 1 "$CODE" "exit code"
  assert_eq 1 "$(grep -c '^todo ddev database' "$T/out")" "todo line"
  cmp -s "$T/before.yaml" "$T/work/.ddev/config.yaml"; assert_eq 0 $? "ddev config unchanged"
}

mariadb_site() { # extra-manifest-json (merged in) ddev-version-line
  local extra="${1:-}"; [ -n "$extra" ] || extra='{}'
  nch_site
  put .netlife/fleet.json "$(jq -c --argjson extra "$extra" '. + {"database":{"type":"mariadb","version":"11.4"}} | del(.preview) + $extra' "$T/work/.netlife/fleet.json")"
  put .ddev/config.yaml "$(printf 'name: nch\ndatabase:\n  type: mariadb\n  %s\n' "${2:-version: \"11.4\"}")"
}

test_mariadb_manifest_matching_ddev_is_ok() {
  mariadb_site
  run_in_work "$SCRIPT" "$T/work" --host servebolt
  assert_eq 1 "$(grep -c '^ok ddev database: mariadb 11.4$' "$T/out")" "ok ddev database"
  assert_eq 0 "$(grep -c 'preview database' "$T/out")" "no preview database line"
}

test_mariadb_manifest_unquoted_version() {
  mariadb_site '{}' 'version: 11.4'
  run_in_work "$SCRIPT" "$T/work" --host servebolt
  assert_eq 1 "$(grep -c '^ok ddev database: mariadb 11.4$' "$T/out")" "ok ddev database"
}

test_mariadb_manifest_mysql_ddev_is_todo() {
  mariadb_site
  ddev_mysql
  run_in_work "$SCRIPT" "$T/work" --host servebolt
  assert_eq 1 "$CODE" "exit code"
  assert_eq 1 "$(grep -c '^todo ddev database: .*expected type: mariadb and version: "11.4"' "$T/out")" "todo names the manifest's engine"
}

test_mariadb_with_preview_block_is_todo() {
  mariadb_site '{"preview":{}}'
  run_in_work "$SCRIPT" "$T/work" --host servebolt
  assert_eq 1 "$CODE" "exit code"
  assert_eq 1 "$(grep -c '^todo preview database: previews run on the MySQL preview server' "$T/out")" "todo preview database"
}

test_invalid_manifest_falls_back_to_mysql() {
  nch_site
  put .netlife/fleet.json '{"database":{"type":"postgres"}}'
  run_in_work "$SCRIPT" "$T/work" --host forge
  assert_eq 1 "$CODE" "exit code"
  assert_eq 1 "$(grep -c '^diff manifest' "$T/out")" "diff manifest"
  assert_eq 1 "$(grep -c '^ok ddev database: mysql 8.0$' "$T/out")" "ddev database checked against mysql 8.0"
}

test_missing_scrub_is_todo() {
  nch_site; rm "$T/work/.netlife/scrub.sql"
  run_in_work "$SCRIPT" "$T/work" --host forge
  assert_eq 1 "$CODE" "exit code"
  assert_eq 1 "$(grep -cFx 'todo scrub: write and review .netlife/scrub.sql before merging (the snapshot runs without it)' "$T/out")" "scrub line"
}

test_missing_php_requirement_is_todo() {
  nch_site
  put composer.json '{"require":{"craftcms/cms":"5.12.4"},"config":{"platform":{"php":"8.3"}}}'
  run_in_work "$SCRIPT" "$T/work" --host forge
  assert_eq 1 "$CODE" "exit code"
  assert_eq 1 "$(grep -c '^todo php requirement: add "php": "^8.3" to require' "$T/out")" "names the version from the platform"
}

test_php_requirement_must_match_platform() {
  nch_site
  put composer.json '{"require":{"php":"^8.1"},"config":{"platform":{"php":"8.2.4"}}}'
  run_in_work "$SCRIPT" "$T/work" --host forge
  assert_eq 1 "$CODE" "exit code"
  assert_eq 1 "$(grep -c "^todo php requirement: require.php is '^8.1' but config.platform.php is '8.2.4'; expected \"^8.2\"" "$T/out")" "mismatch reported"
}

test_php_requirement_without_platform_is_ok() {
  nch_site
  put composer.json '{"require":{"php":">=8.2"}}'
  run_in_work "$SCRIPT" "$T/work" --host forge
  assert_eq 0 "$CODE" "exit code"
  assert_eq 1 "$(grep -c '^ok php requirement: >=8.2' "$T/out")" "kept as declared"
}

test_slug_flag_differs() {
  nch_site; put .netlife/fleet.json '{"slug":"abc"}'
  run_in_work "$SCRIPT" "$T/work" --host forge --slug xyz
  assert_eq 1 "$CODE" "exit code"
  assert_eq 1 "$(grep -c '^diff manifest' "$T/out")" "diff manifest"
}

test_develop_none_written() {
  make_repo
  run_in_work "$SCRIPT" "$T/work" --host forge --develop none --write
  assert_eq null "$(jq -c '.branches.develop' "$T/work/.netlife/fleet.json")" "develop null"
}

test_legacy_preview_removed() {
  nch_site; put .craft-preview.json '{}'
  run_in_work "$SCRIPT" "$T/work" --host forge
  assert_eq 1 "$(grep -c '^diff legacy preview config' "$T/out")" "diff before write"
  run_in_work "$SCRIPT" "$T/work" --host forge --write
  assert_eq 0 "$CODE" "exit code"
  [ ! -e "$T/work/.craft-preview.json" ]; assert_eq 0 $? "file gone"
}

test_missing_preview_caller_is_todo() {
  nch_site
  rm "$T/work/.github/workflows/preview.yml"
  run_in_work "$SCRIPT" "$T/work" --host forge
  assert_eq 1 "$CODE" "exit code"
  assert_eq 1 "$(grep -c '^todo preview caller: no .github/workflows/preview.yml; copy examples/client-repo/.github/workflows/preview.yml from netliferesearch/craft-preview$' "$T/out")" "todo line"
  run_in_work "$SCRIPT" "$T/work" --host forge --write
  assert_eq no "$([ -f "$T/work/.github/workflows/preview.yml" ] && echo yes || echo no)" "--write does not add it"
}

test_missing_preview_caller_without_preview_block_is_note() {
  nch_site
  rm "$T/work/.github/workflows/preview.yml"
  put .netlife/fleet.json '{"$schema":"'"$SCHEMA_URL"'","slug":"nch"}'
  run_in_work "$SCRIPT" "$T/work" --host forge
  assert_eq 0 "$CODE" "exit code unaffected"
  assert_eq 1 "$(grep -c '^note preview caller: no preview block in .netlife/fleet.json, previews not set up$' "$T/out")" "note line"
}

test_preview_caller_present_without_preview_block_is_ok() {
  nch_site
  put .netlife/fleet.json '{"$schema":"'"$SCHEMA_URL"'","slug":"nch"}'
  run_in_work "$SCRIPT" "$T/work" --host forge
  assert_eq 1 "$(grep -c '^ok preview caller: .github/workflows/preview.yml present$' "$T/out")" "ok line"
}

test_preview_caller_present_is_ok() {
  nch_site
  run_in_work "$SCRIPT" "$T/work" --host forge
  assert_eq 1 "$(grep -c '^ok preview caller: .github/workflows/preview.yml present$' "$T/out")" "ok line"
}

test_caller_one_byte_off() {
  nch_site; printf ' ' >> "$T/work/.github/workflows/verify.yml"
  run_in_work "$SCRIPT" "$T/work" --host forge
  assert_eq 1 "$CODE" "exit code"
  assert_eq 1 "$(grep -c '^diff caller verify' "$T/out")" "diff caller verify"
}

test_write_invalid_slug_is_diff() {
  make_repo
  GITHUB_REPOSITORY=o/123 run_in_work "$SCRIPT" "$T/work" --host forge --write
  assert_eq 1 "$CODE" "exit code"
  assert_eq 1 "$(grep -c '^diff manifest' "$T/out")" "diff manifest"
}

test_develop_named_written() {
  make_repo
  run_in_work "$SCRIPT" "$T/work" --host forge --develop staging --write
  assert_eq '"staging"' "$(jq -c '.branches.develop' "$T/work/.netlife/fleet.json")" "develop named"
  assert_eq 1 "$(grep -c '^ok manifest' "$T/out")" "ok manifest"
}

test_existing_manifest_develop_mismatch() {
  nch_site; put .netlife/fleet.json '{"slug":"nch"}'
  run_in_work "$SCRIPT" "$T/work" --host forge --develop none
  assert_eq 1 "$CODE" "exit code"
  assert_eq 1 "$(grep -c '^diff manifest' "$T/out")" "diff manifest"
}

run_tests
