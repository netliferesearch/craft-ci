#!/usr/bin/env bash
# Reports a fleet site's state after its onboarding PR is merged. Read only: nothing is run or written.
#   scripts/onboard-status.sh <owner>/<repo> [--slug S] [--scan]
# Lines: ok|todo|note <check>: <detail>. Exit 0 nothing missing, 1 something missing, 2 usage error.
# The snapshot read key comes from the shared 1Password item (see fleet-lib.sh) and reaches aws only through
# the environment of that call. --scan streams the dump through a pipe and prints counts per table, never values.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/fleet-lib.sh"

BUCKET="netlife-craft-snapshots"
ENDPOINT="https://fra1.digitaloceanspaces.com"
STALE_HOURS=36

usage() { echo "usage: onboard-status.sh <owner>/<repo> [--slug S] [--scan]" >&2; exit 2; }
repo="" slug="" scan=0
while [ $# -gt 0 ]; do
  case "$1" in
    --slug) [ $# -ge 2 ] || usage; slug="$2"; shift 2 ;;
    --scan) scan=1; shift ;;
    -h|--help) usage ;;
    -*) echo "unknown option: $1" >&2; usage ;;
    *) [ -z "$repo" ] || usage; repo="$1"; shift ;;
  esac
done
[[ "$repo" =~ ^[^/]+/[^/]+$ ]] || usage

missing=0
say() { echo "$1"; case "$1" in todo*) missing=1 ;; esac; }

# aws with the read key in its environment for this call only.
read_key="" read_secret=""
aws_s() {
  AWS_ACCESS_KEY_ID="$read_key" AWS_SECRET_ACCESS_KEY="$read_secret" AWS_DEFAULT_REGION=fra1 \
    aws "$@" --endpoint-url "$ENDPOINT"
}

# 1. Latest snapshot run
runs="$(gh run list --repo "$repo" --workflow snapshot.yml --limit 1 --json conclusion,createdAt,url 2>/dev/null)" || runs=""
if ! jq -e 'type == "array"' <<<"$runs" >/dev/null 2>&1; then
  say "todo snapshot run: cannot read runs of $repo"
elif [ "$(jq 'length' <<<"$runs" 2>/dev/null)" = 0 ]; then
  say "todo snapshot run: none yet"
else
  conclusion="$(jq -r '.[0].conclusion // ""' <<<"$runs")"
  created="$(jq -r '.[0].createdAt' <<<"$runs")"
  url="$(jq -r '.[0].url' <<<"$runs")"
  if [ "$conclusion" = success ]; then say "ok snapshot run: success $created"
  else say "todo snapshot run: ${conclusion:-in progress} $created $url"; fi
fi

# 2. Dump presence and age
key=""
if [ -n "$slug" ]; then
  key="snapshots/$slug/latest.sql.gz"
else
  # The key comes from manifest.sh, where snapshot.sh gets its upload key (.snapshot.key, slug, repo name).
  mf="$(mktemp)"; trap 'rm -f "$mf"' EXIT
  gerr="$(mktemp)"; trap 'rm -f "$mf" "$gerr"' EXIT
  gout="$(gh api "repos/$repo/contents/.netlife/fleet.json" 2>"$gerr")"; gcode=$?
  if [ "$gcode" -ne 0 ] && ! grep -qiE 'not found|404' "$gerr"; then
    say "todo snapshot dump: cannot read .netlife/fleet.json (gh failed), pass --slug"
  elif ! jq -r '.content // empty' 2>/dev/null <<<"$gout" \
       | { base64 -d 2>/dev/null || base64 -D 2>/dev/null; } > "$mf" || [ ! -s "$mf" ]; then
    say "todo snapshot dump: no .netlife/fleet.json, pass --slug"
  else
    mout="$(MANIFEST_NO_REMOTE=1 GITHUB_REPOSITORY="$repo" bash "$HERE/manifest.sh" "$mf" 2>/dev/null)" || mout=""
    key="$(sed -n 's/^SNAPSHOT_KEY=//p' <<<"$mout")"
    [ -n "$key" ] || say "todo snapshot dump: manifest invalid, pass --slug"
  fi
fi
if [ -n "$key" ]; then
  read_key="$(op_get SNAPSHOT_READ_KEY)"; read_secret="$(op_get SNAPSHOT_READ_SECRET)"
  if [ -z "$read_key" ] || [ -z "$read_secret" ]; then
    say "todo snapshot dump: cannot read the snapshot read key from 1Password"
  else
    aerr="$(mktemp)"
    head="$(aws_s s3api head-object --bucket "$BUCKET" --key "$key" 2>"$aerr")"; acode=$?
    modified="$(jq -r '.LastModified // empty' <<<"$head" 2>/dev/null)" || modified=""
    if [ "$acode" -eq 127 ] || ! command -v aws >/dev/null 2>&1; then
      say "todo snapshot dump: aws CLI not installed"
    elif [ "$acode" -ne 0 ] || [ -z "$modified" ]; then
      if [ "$acode" -ne 0 ] && grep -qiE 'not found|404' "$aerr"; then
        say "todo snapshot dump: missing"
      else
        reason="$(grep -oE 'AccessDenied|Forbidden|403|InvalidAccessKeyId|SignatureDoesNotMatch|ExpiredToken|Could not connect|timed out|Could not resolve|Unable to locate credentials' "$aerr" | head -1)"
        say "todo snapshot dump: cannot read (${reason:-exit $acode})"
      fi
      rm -f "$aerr"
    else
      rm -f "$aerr"
      then_epoch="$(jq -r 'sub("\\.[0-9]+";"") | sub("\\+00:00$";"Z") | fromdateiso8601' <<<"\"$modified\"" 2>/dev/null)" || then_epoch=""
      if [[ "$then_epoch" =~ ^[0-9]+$ ]]; then
        hours=$(( ($(date +%s) - then_epoch) / 3600 ))
        if [ "$hours" -gt "$STALE_HOURS" ]; then say "note snapshot dump: $hours hours old"
        else say "ok snapshot dump: $key, $hours hours old"; fi
      else
        say "ok snapshot dump: $key, age unknown"
      fi
      # 3. Personal data scan
      if [ "$scan" = 1 ]; then
        scan_ok=1
        found="$(aws_s s3 cp "s3://$BUCKET/$key" - 2>/dev/null | gunzip -c 2>/dev/null | awk -f "$HERE/pii-scan.awk" 2>/dev/null)" || scan_ok=0
        if [ "$scan_ok" = 0 ]; then say "todo personal data: cannot read the dump"
        elif [ -z "$found" ]; then say "ok personal data: no matches"
        else
          while IFS=$'\t' read -r tbl em ph; do
            if [ "$tbl" = projectconfig ]; then
              # projectconfig holds the committed config/project YAML, so a hit there is a review note.
              say "note personal data: projectconfig $em e-mail, $ph phone (committed project config, review it)"
            else
              say "todo personal data: $tbl $em e-mail, $ph phone"
            fi
          done <<<"$found"
        fi
      fi
    fi
  fi
fi

exit "$missing"
