#!/usr/bin/env bash
# Tests for scripts/onboard-status.sh. gh, op and aws are stubs in $T/bin. aws logs its arguments and the
# AWS_ACCESS_KEY_ID it saw to $T/aws.log; head-object and "s3 cp ... -" answer from files in $T/aws.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SCRIPT="$ROOT/scripts/onboard-status.sh"
R="Feedsystem/site"

iso_hours_ago() { # n → ISO timestamp n hours ago (BSD and GNU date)
  local e=$(( $(date +%s) - $1 * 3600 ))
  date -u -r "$e" +%Y-%m-%dT%H:%M:%S.000+00:00 2>/dev/null || date -u -d "@$e" +%Y-%m-%dT%H:%M:%S.000+00:00
}

setup() { # run json, dump age in hours ("" = missing), dump fixture ("" = none)
  T="$(mktemp -d)"; mkdir -p "$T/bin" "$T/gh" "$T/aws"; : > "$T/aws.log"
  printf '%s' "$1" > "$T/gh/runs"
  if [ -n "$2" ]; then printf '{"LastModified":"%s"}' "$(iso_hours_ago "$2")" > "$T/aws/head"; fi
  if [ -n "$3" ]; then gzip -c "$ROOT/tests/fixtures/pii/$3.sql" > "$T/aws/dump.gz"; fi
  cat > "$T/bin/gh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$T/gh.log"
case "\$1 \$2" in
  "run list") cat "$T/gh/runs" ;;
  "api repos/"*) [ -f "$T/gh/manifest" ] && cat "$T/gh/manifest" && exit 0; [ -f "$T/gh/api-fail" ] && { echo "gh: Bad credentials (HTTP 401)" >&2; exit 1; }; echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  *) exit 1 ;;
esac
EOF
  cat > "$T/bin/op" <<EOF
#!/usr/bin/env bash
[ -f "$T/op-none" ] && exit 1
case "\$*" in
  *SNAPSHOT_READ_KEY) printf 'AKIA-TEST' ;;
  *SNAPSHOT_READ_SECRET) printf 'SECRET-TEST' ;;
  *) exit 1 ;;
esac
EOF
  cat > "$T/bin/aws" <<EOF
#!/usr/bin/env bash
printf 'AWS_ACCESS_KEY_ID=%s AWS_SECRET_ACCESS_KEY=%s ARGS=%s\n' "\$AWS_ACCESS_KEY_ID" "\$AWS_SECRET_ACCESS_KEY" "\$*" >> "$T/aws.log"
case "\$1 \$2" in
  "s3api head-object")
    [ -f "$T/aws/head-code" ] && { cat "$T/aws/head-msg" >&2; exit "\$(cat "$T/aws/head-code")"; }
    [ -f "$T/aws/head" ] && cat "$T/aws/head" || { echo "An error occurred (404) when calling the HeadObject operation: Not Found" >&2; exit 254; } ;;
  "s3 cp") [ -f "$T/aws/cp-fail" ] && { echo "AccessDenied nordmann" >&2; exit 1; }; cat "$T/aws/dump.gz" ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$T/bin/gh" "$T/bin/op" "$T/bin/aws"
  : > "$T/gh.log"
}
RUN_OK='[{"conclusion":"success","createdAt":"2026-12-14T03:00:00Z","url":"https://github.com/Feedsystem/site/actions/runs/1"}]'

run() { CODE=0; PATH="$T/bin:$PATH" bash "$SCRIPT" "$@" > "$T/out" 2>&1 < /dev/null || CODE=$?; }
has() { grep -c "$1" "$T/out"; }

test_all_green() {
  setup "$RUN_OK" 5 ""
  run "$R" --slug abc
  assert_eq 0 "$CODE" "exit"
  assert_eq 1 "$(has '^ok snapshot run: success 2026-12-14T03:00:00Z$')" "run"
  assert_eq 1 "$(has '^ok snapshot dump: snapshots/abc/latest.sql.gz, 5 hours old$')" "dump"
}
test_no_run_yet() {
  setup "[]" 5 ""
  run "$R" --slug abc
  assert_eq 1 "$CODE" "exit"
  assert_eq 1 "$(has '^todo snapshot run: none yet$')" "none yet"
}
test_failed_run() {
  setup '[{"conclusion":"failure","createdAt":"2026-12-14T03:00:00Z","url":"https://example.test/run/9"}]' 5 ""
  run "$R" --slug abc
  assert_eq 1 "$CODE" "exit"
  assert_eq 1 "$(has '^todo snapshot run: failure 2026-12-14T03:00:00Z https://example.test/run/9$')" "failure"
}
test_dump_missing() {
  setup "$RUN_OK" "" ""
  run "$R" --slug abc
  assert_eq 1 "$CODE" "exit"
  assert_eq 1 "$(has '^todo snapshot dump: missing$')" "missing"
}
test_old_dump_is_a_note() {
  setup "$RUN_OK" 50 ""
  run "$R" --slug abc
  assert_eq 0 "$CODE" "exit"
  assert_eq 1 "$(has '^note snapshot dump: 50 hours old$')" "note"
}
manifest() { printf '{"content":"%s"}' "$(printf '%s' "$1" | base64 | tr -d '\n')" > "$T/gh/manifest"; }
test_slug_from_manifest() {
  setup "$RUN_OK" 5 ""; manifest '{"slug":"abc"}'
  run "$R"
  assert_eq 0 "$CODE" "exit"
  assert_eq 1 "$(grep -c -- '--key snapshots/abc/latest.sql.gz' "$T/aws.log")" "key in aws log"
}
test_slug_derived_from_repo_name() {
  setup "$RUN_OK" 5 ""; manifest '{}'
  run "Feedsystem/My-Site"
  assert_eq 0 "$CODE" "exit"
  assert_eq 1 "$(grep -c -- '--key snapshots/mysite/latest.sql.gz' "$T/aws.log")" "derived key"
}
test_snapshot_key_honoured() {
  setup "$RUN_OK" 5 ""; manifest '{"slug":"abc","snapshot":{"key":"custom/path.sql.gz"}}'
  run "$R"
  assert_eq 1 "$(grep -c -- '--key custom/path.sql.gz' "$T/aws.log")" "custom key"
}
test_slug_flag_overrides_manifest() {
  setup "$RUN_OK" 5 ""; manifest '{"slug":"abc"}'
  run "$R" --slug zzz
  assert_eq 1 "$(grep -c -- '--key snapshots/zzz/latest.sql.gz' "$T/aws.log")" "flag key"
}
test_no_manifest() {
  setup "$RUN_OK" 5 ""
  run "$R"
  assert_eq 1 "$CODE" "exit"
  assert_eq 1 "$(has '^todo snapshot dump: no .netlife/fleet.json, pass --slug$')" "no manifest"
}
test_manifest_api_failure_is_not_absent() {
  setup "$RUN_OK" 5 ""; : > "$T/gh/api-fail"
  run "$R"
  assert_eq 1 "$CODE" "exit"
  assert_eq 0 "$(has 'no .netlife/fleet.json')" "no absence claim"
  assert_eq 1 "$(has '^todo snapshot dump: cannot read .netlife/fleet.json')" "cannot read"
}
test_dump_missing_is_404() {
  setup "$RUN_OK" "" ""
  run "$R" --slug abc
  assert_eq 1 "$CODE" "exit"
  assert_eq 1 "$(has '^todo snapshot dump: missing$')" "missing"
}
test_dump_aws_not_installed() {
  setup "$RUN_OK" "" ""; echo 127 > "$T/aws/head-code"; echo "aws: command not found" > "$T/aws/head-msg"
  run "$R" --slug abc
  assert_eq 1 "$CODE" "exit"
  assert_eq 1 "$(has '^todo snapshot dump: aws CLI not installed$')" "not installed"
}
test_dump_access_denied() {
  setup "$RUN_OK" "" ""; echo 255 > "$T/aws/head-code"; echo "An error occurred (AccessDenied) when calling HeadObject: nordmann" > "$T/aws/head-msg"
  run "$R" --slug abc
  assert_eq 1 "$CODE" "exit"
  assert_eq 1 "$(has '^todo snapshot dump: cannot read (AccessDenied)$')" "cannot read"
  assert_eq 0 "$(has 'missing\|nordmann')" "not missing, no error text"
}
test_scan_projectconfig_is_a_note() {
  setup "$RUN_OK" 5 projectconfig
  run "$R" --slug abc --scan
  assert_eq 0 "$CODE" "exit, a note is not missing"
  assert_eq 1 "$(has '^note personal data: projectconfig 1 e-mail, 0 phone')" "note"
  assert_eq 0 "$(has '^todo personal data')" "no todo"
  assert_eq 0 "$(grep -ci 'kari\|gmail' "$T/out")" "no values"
}
test_invalid_manifest() {
  setup "$RUN_OK" 5 ""; manifest '{"slug":"Bad Slug!"}'
  run "$R"
  assert_eq 1 "$CODE" "exit"
  assert_eq 1 "$(has '^todo snapshot dump: manifest invalid, pass --slug$')" "invalid"
}
test_runs_not_json() {
  setup "oops not json" 5 ""
  run "$R" --slug abc
  assert_eq 1 "$(has '^todo snapshot run: cannot read runs')" "cannot read"
}
test_scan_failure_is_not_clean() {
  setup "$RUN_OK" 5 dirty; : > "$T/aws/cp-fail"
  run "$R" --slug abc --scan
  assert_eq 1 "$CODE" "exit"
  assert_eq 1 "$(has '^todo personal data: cannot read the dump$')" "failed scan"
  assert_eq 0 "$(has 'no matches\|nordmann')" "no clean claim, no error text"
}
test_scan_truncated_gzip() {
  setup "$RUN_OK" 5 dirty; head -c 100 "$T/aws/dump.gz" > "$T/aws/cut"; mv "$T/aws/cut" "$T/aws/dump.gz"
  run "$R" --slug abc --scan
  assert_eq 1 "$CODE" "exit"
  assert_eq 1 "$(has '^todo personal data: cannot read the dump$')" "truncated"
}
test_scan_clean() {
  setup "$RUN_OK" 5 clean
  run "$R" --slug abc --scan
  assert_eq 0 "$CODE" "exit"
  assert_eq 1 "$(has '^ok personal data: no matches$')" "clean"
}
test_scan_dirty() {
  setup "$RUN_OK" 5 dirty
  run "$R" --slug abc --scan
  assert_eq 1 "$CODE" "exit"
  assert_eq 1 "$(has '^todo personal data: formie_submissions 2 e-mail, 1 phone$')" "counts"
}
test_scan_prints_counts_never_values() {
  setup "$RUN_OK" 5 dirty
  run "$R" --slug abc --scan
  assert_eq 0 "$(grep -ci 'nordmann\|912\|hotmail' "$T/out")" "no values"
}
test_scan_only_with_flag() {
  setup "$RUN_OK" 5 dirty
  run "$R" --slug abc
  assert_eq 0 "$(grep -c 's3 cp' "$T/aws.log")" "no download"
  assert_eq 0 "$(has 'personal data')" "no scan line"
}
test_read_key_from_item_not_printed() {
  setup "$RUN_OK" 5 clean
  run "$R" --slug abc --scan
  assert_eq 1 "$(grep -c '^AWS_ACCESS_KEY_ID=AKIA-TEST AWS_SECRET_ACCESS_KEY=SECRET-TEST ARGS=s3api' "$T/aws.log")" "env on head-object"
  assert_eq 1 "$(grep -c '^AWS_ACCESS_KEY_ID=AKIA-TEST AWS_SECRET_ACCESS_KEY=SECRET-TEST ARGS=s3 cp' "$T/aws.log")" "env on cp"
  assert_eq 0 "$(grep -c 'AKIA-TEST\|SECRET-TEST' "$T/out")" "not in output"
  assert_eq 0 "$(sed 's/.*ARGS=//' "$T/aws.log" | grep -c 'AKIA-TEST\|SECRET-TEST')" "not in args"
}
test_unreadable_item() {
  setup "$RUN_OK" 5 clean; : > "$T/op-none"
  run "$R" --slug abc --scan
  assert_eq 1 "$CODE" "exit"
  assert_eq 1 "$(has '^ok snapshot run: success')" "run still checked"
  assert_eq 1 "$(has '^todo snapshot dump: cannot read the snapshot read key from 1Password$')" "todo"
  assert_eq 0 "$(has 'personal data')" "scan skipped"
  assert_eq 0 "$(wc -l < "$T/aws.log" | tr -d ' ')" "aws not called"
}
test_read_only_and_usage() {
  setup "$RUN_OK" 5 ""
  run "$R" --slug abc
  assert_eq 0 "$(grep -c 'workflow run\|secret set' "$T/gh.log")" "no writes"
  run
  assert_eq 2 "$CODE" "usage exit"
}
run_tests
