#!/usr/bin/env bash
# Mechanical guards for the onboard-site skill: the scripts and flags it names exist, its frontmatter
# is valid, and it never tells Claude to read a secret or the server-setup file.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SKILL_DIR="$ROOT/.claude/skills/onboard-site"

skill_files() { ls "$SKILL_DIR"/*.md 2>/dev/null; }

test_skill_files_present() {
  local f
  for f in SKILL.md conventions.md hosts.md first-preview.md; do
    assert_eq yes "$([ -s "$SKILL_DIR/$f" ] && echo yes || echo no)" "$f present"
  done
}

test_referenced_scripts_exist() {
  local files path
  files="$(skill_files)"
  [ -n "$files" ] || { assert_eq "skill files" "none" "skill files"; return; }
  # shellcheck disable=SC2086
  for path in $(grep -oh 'scripts/[A-Za-z0-9._-]\+' $files | sort -u); do
    assert_eq yes "$([ -f "$ROOT/$path" ] && echo yes || echo no)" "$path exists"
  done
}

test_invoked_scripts_are_executable_in_git() {
  local files path mode
  files="$(skill_files)"
  [ -n "$files" ] || { assert_eq "skill files" "none" "skill files"; return; }
  # shellcheck disable=SC2086
  for path in $(grep -oh 'scripts/[A-Za-z0-9._-]\+\.sh' $files | sort -u); do
    case "$path" in scripts/fleet-lib.sh) continue ;; esac
    mode="$(git -C "$ROOT" ls-files -s -- "$path" | cut -d' ' -f1)"
    assert_eq 100755 "$mode" "$path is executable in git"
  done
}

test_flags_exist_in_usage() {
  local files name usage flag checked=0
  files="$(skill_files)"
  [ -n "$files" ] || { assert_eq "skill files" "none" "skill files"; return; }
  for name in onboard.sh onboard-secrets.sh onboard-status.sh; do
    usage="$(grep -m1 'echo "usage: ' "$ROOT/scripts/$name")"
    # The text after the script name, up to the end of a code span or the line.
    # shellcheck disable=SC2086
    for flag in $(grep -oh "${name//./\\.} [^\`]*" $files | grep -o -- '--[a-z][a-z-]*' | sort -u); do
      checked=$((checked + 1))
      case "$usage" in
        *"[$flag "*|*"[$flag]"*) ;;
        *) assert_eq "in usage" "missing" "$name $flag" ;;
      esac
    done
  done
  assert_eq yes "$([ "$checked" -gt 0 ] && echo yes || echo no)" "some flags were checked"
}

test_frontmatter() {
  local f="$SKILL_DIR/SKILL.md"
  assert_eq "---" "$(head -1 "$f" 2>/dev/null)" "first line"
  assert_eq 1 "$(sed -n '2,/^---$/p' "$f" 2>/dev/null | grep -c '^name: onboard-site$')" "name"
  assert_eq 1 "$(sed -n '2,/^---$/p' "$f" 2>/dev/null | grep -c '^description: .')" "description"
}

test_no_secret_reading_commands() {
  local files hits
  files="$(skill_files)"
  [ -n "$files" ] || { assert_eq "skill files" "none" "skill files"; return; }
  # shellcheck disable=SC2086
  hits="$(grep -nE 'op read|gh secret get|cat .*server-setup|less .*server-setup' $files)"
  assert_eq "" "$hits" "secret-reading commands"
  # shellcheck disable=SC2086
  assert_eq "" "$(grep -n -- '--reveal' $files)" "no --reveal"
  # op item get only with the label-only filter, so no field value reaches the terminal.
  # shellcheck disable=SC2086
  assert_eq "" "$(grep -n 'op item get' $files | grep -vF "| jq -r '.fields[].label'")" "op item get without the label filter"
  # The developer opens the server-setup file; the skill says so in these words.
  # shellcheck disable=SC2086
  assert_eq yes "$(grep -q 'open it yourself' $files && echo yes || echo no)" "developer opens the file"
}

# Shell variables do not survive between Claude's tool calls, so commands never carry one over.
test_no_shell_variables_across_calls() {
  local files
  files="$(skill_files)"
  [ -n "$files" ] || { assert_eq "skill files" "none" "skill files"; return; }
  # shellcheck disable=SC2086
  assert_eq "" "$(grep -nE '\$R?WORK|^[A-Z]+=\"?\$\(mktemp' $files)" "WORK-style variables"
}

run_tests
