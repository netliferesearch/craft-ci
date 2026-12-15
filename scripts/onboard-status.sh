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
if [ -z "$runs" ]; then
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
if [ -z "$slug" ]; then
  manifest="$(gh api "repos/$repo/contents/.netlife/fleet.json" 2>/dev/null)" || manifest=""
  slug="$(jq -r '.content // empty' <<<"$manifest" 2>/dev/null | { base64 -d 2>/dev/null || base64 -D 2>/dev/null; } | jq -r '.slug // empty' 2>/dev/null)" || slug=""
fi
if [ -z "$slug" ]; then
  say "todo snapshot dump: no slug, pass --slug"
else
  read_key="$(op_get SNAPSHOT_READ_KEY)"; read_secret="$(op_get SNAPSHOT_READ_SECRET)"
  if [ -z "$read_key" ] || [ -z "$read_secret" ]; then
    say "todo snapshot dump: cannot read the snapshot read key from 1Password"
  else
    key="snapshots/$slug/latest.sql.gz"
    head="$(aws_s s3api head-object --bucket "$BUCKET" --key "$key" 2>/dev/null)" || head=""
    modified="$(jq -r '.LastModified // empty' <<<"$head" 2>/dev/null)" || modified=""
    if [ -z "$modified" ]; then
      say "todo snapshot dump: missing"
    else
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
        found="$(aws_s s3 cp "s3://$BUCKET/$key" - 2>/dev/null | gunzip -c 2>/dev/null | awk -f "$HERE/pii-scan.awk")"
        if [ -z "$found" ]; then say "ok personal data: no matches"
        else
          while IFS=$'\t' read -r tbl em ph; do
            say "todo personal data: $tbl $em e-mail, $ph phone"
          done <<<"$found"
        fi
      fi
    fi
  fi
fi

exit "$missing"
