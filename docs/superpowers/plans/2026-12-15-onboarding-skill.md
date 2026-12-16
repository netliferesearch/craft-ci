# Onboarding Skill Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A Claude Code skill that guides a teammate new to fleet CI through onboarding one site, backed by script changes so every shared secret comes from one 1Password item and the secrets step runs without a terminal.

**Architecture:** The tested bash scripts stay the single source of truth. `onboard-secrets.sh` gains a default 1Password item, organisation awareness, flags for everything it prompts for, and Craft Cloud support. A new read-only `onboard-status.sh` reports the after-merge state (snapshot run, dump, personal-data scan). The skill in `.claude/skills/onboard-site/` orchestrates the scripts and explains each step.

**Tech Stack:** bash, `gh`, `op` (1Password CLI), `aws` CLI against DigitalOcean Spaces, `jq`; tests in `tests/*.test.sh` using `tests/lib.sh` and PATH stubs.

**Spec:** `docs/superpowers/specs/2026-12-15-onboarding-skill-design.md`

## Global Constraints

- Default 1Password item: `op://tek_admin/Craft Fleet CI`; default account `netlife.1password.com`. Overrides: `FLEET_OP_ITEM`, `FLEET_OP_ACCOUNT`.
- Field labels in the item are the exact GitHub names: `FORGE_API_TOKEN`, `PREVIEW_BASIC_AUTH_PASSWORD`, `SNAPSHOT_READ_KEY`, `SNAPSHOT_READ_SECRET`, `SNAPSHOT_WRITE_KEY`, `SNAPSHOT_WRITE_SECRET`, `RENOVATE_PUSH_TOKEN`, `FORGE_ORG`, `FORGE_PREVIEW_SERVER_ID`, plus `RENOVATE_PUSH_TOKEN_EXPIRES` (YYYY-MM-DD).
- No secret value is ever printed to stdout/stderr, by any script, in any path (success, skip, error).
- Output lines keep the format `ok|diff|todo|note <check>: <detail>`; exit 0 nothing missing, 1 something missing, 2 usage error.
- Dry run by default; writes only with `--apply`.
- Works on macOS (BSD) and Linux (GNU): no `date -d`, no `stat -c` without the `-f` fallback, no `grep -P`.
- Snapshot bucket `netlife-craft-snapshots`, region `fra1`, endpoint `https://fra1.digitaloceanspaces.com`, key `snapshots/<slug>/latest.sql.gz`.
- Organisation awareness uses the same rules as `scripts/onboard.sh:273-304` (org secrets via `repos/<repo>/actions/organization-secrets`, App = `RENOVATE_APP_CLIENT_ID` variable and `RENOVATE_APP_PRIVATE_KEY` secret both visible).
- Subagents commit on the branch `onboarding-skill` and never push.
- Run all tests with: `for t in tests/*.test.sh; do bash "$t" || exit 1; done`

## Review Focus

1. `op` signed in only to another account, or the item missing: one clear `note` line, fall back to the old behaviour, never hang. (Task 1 test `test_unreadable_item_falls_back_once`)
2. The skill runs scripts with stdin not a terminal: a missing fact without a flag gives `todo`, never waits on `read`. (Task 2 test `test_no_terminal_missing_flag_is_todo`)
3. Org secrets API returns 403 (developer is not repo admin): names are treated as unknown and still set on the repo, not skipped. (Task 1 test `test_org_api_denied_sets_on_repo`)
4. A secret value with spaces, `$` or a trailing newline from `op read` reaches `gh secret set` byte-exact (minus `op`'s trailing newline). (Task 1 test `test_value_passed_verbatim`)
5. The personal-data scan on a multi-GB dump streams (`gunzip -c | awk`), and prints counts only, even for a table name or a match inside a long line. (Task 4 test `test_scan_prints_counts_never_values`)

---

### Task 1: onboard-secrets.sh reads the shared item and knows what the org provides

**Files:**
- Modify: `scripts/onboard-secrets.sh` (header comment, `SHARED`, shared loop at ~line 104-117, variables loop at ~line 126-137)
- Modify: `tests/onboard-secrets.test.sh` (op stub, existing tests, new tests)
- Modify: `README.md` ("Setting the secrets", ~line 280-300)

**Interfaces:**
- Produces: `onboard-secrets.sh` reads `op read --account "$FLEET_OP_ACCOUNT" "$FLEET_OP_ITEM/<NAME>"`; new line kinds `ok secret <NAME>: organisation`, `ok variable <NAME>: from 1Password`, `note 1password: cannot read <item> in <account>; ...`, `todo renovate token: expires <date>` / `note renovate token: expires <date>`.

- [ ] **Step 1: Update the op stub** so it finds the `op://` argument wherever it is (`for a; do case "$a" in op://*) ref="$a";; esac; done; name="${ref##*/}"`), logs `$*` to `$T/op.log`, and add a gh stub branch for `api repos/*/actions/organization-secrets*` and `...organization-variables*` that cats `$T/gh/org-secrets` / `$T/gh/org-variables` (JSON `{"secrets":[{"name":..}]}`) or exits 1 with `HTTP 403` on stderr when the file is absent. Existing tests must still pass after this step (run them).

- [ ] **Step 2: Write the failing tests**

```bash
test_default_item_and_account() {        # no FLEET_OP_ITEM set
  setup "" ""; for n in $ALL_SHARED FORGE_ORG FORGE_PREVIEW_SERVER_ID; do printf 'v-%s' "$n" > "$T/op/$n"; done
  run $'\nx\n\nh\n\n' "$R" --apply                # piped answers; Task 2 converts this to flags
  assert_eq 1 "$(grep -c -- '--account netlife.1password.com op://tek_admin/Craft Fleet CI/FORGE_API_TOKEN' "$T/op.log")" "default ref"
  assert_eq 1 "$(grep -c 'variable set FORGE_ORG --repo Feedsystem/site --body v-FORGE_ORG' "$T/gh.log")" "variable from item"
}
test_org_secret_is_not_set_on_repo()      # org-secrets has SNAPSHOT_READ_KEY → "ok secret SNAPSHOT_READ_KEY: organisation", was_set no
test_org_api_denied_sets_on_repo()        # no org-secrets file (403) → SNAPSHOT_READ_KEY set from the item
test_push_token_only_without_app()        # no App → RENOVATE_PUSH_TOKEN set; org-variables has RENOVATE_APP_CLIENT_ID and org-secrets has RENOVATE_APP_PRIVATE_KEY → "ok secret RENOVATE_PUSH_TOKEN: not needed, GitHub App" and not set
test_like_wins_over_item_for_variables()  # --like given and item has FORGE_ORG → value from the like repo
test_org_variable_is_not_set_on_repo()    # org-variables has FORGE_ORG → "ok variable FORGE_ORG: organisation", no variable set
test_unreadable_item_falls_back_once()    # op stub fails for every field, stdin not a terminal → exactly one "note 1password:" line, shared names "todo ... skipped, no value given"
test_value_passed_verbatim()              # op file 'a b $c' → $T/set/FORGE_API_TOKEN is exactly 'a b $c'
test_push_token_expiry()                  # RENOVATE_PUSH_TOKEN_EXPIRES 10 days ahead → "todo renovate token: expires <date>"; 90 days ahead → "note renovate token: expires <date>"
```

Write each as a full test in the file's existing style. Compute "N days ahead" in the test with `date -u -v+10d +%F 2>/dev/null || date -u -d '+10 days' +%F`.

- [ ] **Step 3: Run to verify they fail**

Run: `bash tests/onboard-secrets.test.sh`
Expected: the new tests FAIL, existing ones pass.

- [ ] **Step 4: Implement in `scripts/onboard-secrets.sh`**

- `FLEET_OP_ITEM="${FLEET_OP_ITEM:-op://tek_admin/Craft Fleet CI}"`, `FLEET_OP_ACCOUNT="${FLEET_OP_ACCOUNT:-netlife.1password.com}"`, one helper `op_get NAME` → value on stdout, empty on failure. Every `op read` in the script (including the prompt-answer path) passes `--account`.
- Probe the item once (`op_get FORGE_API_TOKEN` or a field read); on failure print the single `note 1password:` line and skip further item reads.
- Org lookups: copy the `where` logic from `onboard.sh` (repo, org, or ""), with 403 meaning "not visible".
- `RENOVATE_PUSH_TOKEN` handled after the shared loop: skipped with the App, otherwise like a shared secret. Expiry from field `RENOVATE_PUSH_TOKEN_EXPIRES`, compared as `YYYY-MM-DD` strings against today and today+30 (portable date as in the test).
- Variables: `--like` first, then the item, else `todo`.
- Header comment: drop "Run this in your own terminal, not through an assistant"; say the server-setup file must be opened by a person.

- [ ] **Step 5: Run all tests**

Run: `for t in tests/*.test.sh; do bash "$t" || exit 1; done`
Expected: all pass.

- [ ] **Step 6: README** — in "Setting the secrets", document the default item and account, the field list (Global Constraints), org skipping and the App rule for `RENOVATE_PUSH_TOKEN`. Remove "As organization secrets the shared six would not need setting per repo; that takes an organization admin."

- [ ] **Step 7: Commit**

```bash
git add scripts/onboard-secrets.sh tests/onboard-secrets.test.sh README.md
git commit -m "onboard-secrets: default 1Password item, organisation secrets and the App"
```

---

### Task 2: onboard-secrets.sh runs without a terminal

**Files:**
- Modify: `scripts/onboard-secrets.sh` (usage, arg parsing, `ask`, DB and SSH sections ~line 169-230)
- Modify: `tests/onboard-secrets.test.sh`
- Modify: `README.md`

**Interfaces:**
- Consumes: Task 1's `op_get`.
- Produces: flags `--db-host H --db-name N --db-user U --ssh-host H --ssh-user U`; usage line `onboard-secrets.sh <owner>/<repo> [--host forge|servebolt|cloud] [--like <owner>/<repo>] [--db-host H] [--db-name N] [--db-user U] [--ssh-host H] [--ssh-user U] [--apply]`. The last output line with `--apply` and server steps stays `note server setup: two steps ... are in <path>` (the skill parses the path after ` are in `).

- [ ] **Step 1: Write the failing tests**

```bash
test_flags_replace_prompts()              # --db-name sitedb --ssh-host 203.0.113.5 --apply, stdin empty → SOURCE_DB_NAME=sitedb, SOURCE_SSH_HOST=203.0.113.5, SOURCE_DB_HOST=127.0.0.1, SOURCE_SSH_USER=forge
test_no_terminal_missing_flag_is_todo()   # --apply, stdin </dev/null, no --db-name → "todo secret SOURCE_DB_NAME: skipped, no database name given", exit 1, finishes (wrap run in `timeout 10` if available, else rely on stdin being /dev/null)
test_servebolt_has_no_default_ssh_user()  # --host servebolt --ssh-host h --db-name d, no --ssh-user → "todo secret SOURCE_SSH_USER: skipped, no SSH user given", no key generated
test_steps_path_is_last_note()            # Forge --apply with server steps → `tail -1 "$T/out"` matches '^note server setup: .* are in /'
```

- [ ] **Step 2: Run to verify they fail**

Run: `bash tests/onboard-secrets.test.sh`
Expected: new tests FAIL.

- [ ] **Step 3: Implement** — a flag value is used as the answer; prompts appear only when the flag is missing and stdin is a terminal (`[ -t 0 ]`); without a terminal the default applies where one exists (`127.0.0.1`, `snapshot_<repo>`, `forge` for Forge), otherwise empty → the existing "skipped" todo. Servebolt: no SSH user default; missing user skips the SSH part like a missing host. Prompts are for terminals only: drop piped-answer support and convert every existing test that pipes answers to flags. Reorder the closing output so the explanatory lines ("Open it with", "It holds the database password") come before the `note server setup:` line, which is printed last.

- [ ] **Step 4: Run all tests**

Run: `for t in tests/*.test.sh; do bash "$t" || exit 1; done`
Expected: all pass.

- [ ] **Step 5: README** — flags table next to the "asked" row; example with flags.

- [ ] **Step 6: Commit**

```bash
git add scripts/onboard-secrets.sh tests/onboard-secrets.test.sh README.md
git commit -m "onboard-secrets: flags for every prompted fact, no waiting without a terminal"
```

---

### Task 3: onboard-secrets.sh handles Craft Cloud sites

**Files:**
- Modify: `scripts/onboard-secrets.sh` (Cloud branch, currently ~line 138-142)
- Modify: `tests/onboard-secrets.test.sh` (replace `test_cloud_handles_shared_only`)
- Modify: `README.md`

**Interfaces:**
- Consumes: Task 1 `op_get` and `where`; Task 2 flags `--db-host --db-name --db-user`.
- Produces: flags `--cloud-project-id ID --cloud-environment-id ID --cloud-asset-cdn true|false --signing-key-ref op://... --db-password-ref op://...`.

- [ ] **Step 1: Write the failing tests**

```bash
test_cloud_sets_console_values_and_refs()   # --host cloud --cloud-project-id p1 --cloud-environment-id e1 --cloud-asset-cdn true --signing-key-ref op://Client/Cloud/signing --apply, op has "signing" → CRAFT_CLOUD_PROJECT_ID=p1, CRAFT_CLOUD_ENVIRONMENT_ID=e1, CRAFT_CLOUD_USE_ASSET_CDN=true, CRAFT_CLOUD_SIGNING_KEY=<op value>
test_cloud_with_backup_uses_db_names()      # gh stub answers `api repos/<R>/contents/.github/workflows/backup-database.yml` with 200 → --db-host h --db-name n --db-user u --db-password-ref op://Client/DB/password sets DB_HOST DB_NAME DB_USER DB_PASSWORD, no SOURCE_*
test_cloud_without_backup_uses_source_names() # contents API 404 → same flags set SOURCE_DB_HOST/NAME/USER/PASSWORD, no SSH secrets, no generated password
test_cloud_rejects_plain_signing_key()      # --signing-key-ref notaref → exit 2 usage
test_cloud_missing_values_are_todo()        # --host cloud --apply, no flags, no terminal → todo per missing CRAFT_CLOUD_* name with "from the Craft Cloud console, production environment"
```

- [ ] **Step 2: Run to verify they fail**

Run: `bash tests/onboard-secrets.test.sh`
Expected: new tests FAIL.

- [ ] **Step 3: Implement** — backup detection via `gh api repos/$repo/contents/.github/workflows/backup-database.yml` (200 = backup, 404 = none, other error = `todo` and stop the Cloud DB part). `--cloud-asset-cdn` accepts only `true|false`. Ref flags accept only `op://` values and are read with `op read --account "$FLEET_OP_ACCOUNT"` unless the ref names another account; if unreadable → `todo ... 1Password could not read that reference`. Cloud never generates a DB password or SSH key and writes no server-setup file.

- [ ] **Step 4: Run all tests**

Run: `for t in tests/*.test.sh; do bash "$t" || exit 1; done`
Expected: all pass.

- [ ] **Step 5: README** — Cloud row in the secrets table, an example command.

- [ ] **Step 6: Commit**

```bash
git add scripts/onboard-secrets.sh tests/onboard-secrets.test.sh README.md
git commit -m "onboard-secrets: Craft Cloud console values and 1Password references"
```

---

### Task 4: onboard-status.sh reports the state after the merge

**Files:**
- Create: `scripts/onboard-status.sh`
- Create: `scripts/pii-scan.awk`
- Create: `tests/onboard-status.test.sh`
- Create: `tests/fixtures/pii/clean.sql`, `tests/fixtures/pii/dirty.sql`
- Modify: `README.md` (new section "After the merge", layout list)

**Interfaces:**
- Consumes: Task 1 defaults (`FLEET_OP_ITEM`, `FLEET_OP_ACCOUNT`), fields `SNAPSHOT_READ_KEY`, `SNAPSHOT_READ_SECRET`.
- Produces: `onboard-status.sh <owner>/<repo> [--slug S] [--scan]`. Lines:
  - `ok snapshot run: success <createdAt>` | `todo snapshot run: none yet` | `todo snapshot run: <conclusion> <createdAt> <url>`
  - `ok snapshot dump: snapshots/<slug>/latest.sql.gz, <n> hours old` | `todo snapshot dump: missing` | `note snapshot dump: <n> hours old` (over 36)
  - with `--scan`: `ok personal data: no matches` | `todo personal data: <table> <n> e-mail, <m> phone` (one line per table)
  - Exit 0 / 1 / 2 as in Global Constraints. Read-only: no `gh workflow run`, no writes.
- `pii-scan.awk`: reads SQL on stdin, prints `<table>\t<emails>\t<phones>` for tables with matches, nothing else.

- [ ] **Step 1: Fixtures** — `clean.sql`: `INSERT INTO \`users\`` rows with `@example.com` addresses and the scrub's replacement values (read `scripts/scrub.sql` for them). `dirty.sql`: the same plus one `INSERT INTO \`formie_submissions\`` row with `kari.nordmann@gmail.com` and `+47 912 34 567`, and one 20 000-character line with an address at the end.

- [ ] **Step 2: Write the failing tests** (stubs for `gh`, `op`, `aws` in `$T/bin`; `aws s3api head-object` prints `{"LastModified":"<iso>"}` or exits 255; `aws s3 cp ... -` cats a gzipped fixture)

```bash
test_all_green()                          # run success, dump 5 h old → exit 0, "ok snapshot run", "ok snapshot dump"
test_no_run_yet()                         # gh run list returns [] → "todo snapshot run: none yet", exit 1
test_failed_run()                         # conclusion failure → todo with the run url
test_dump_missing()                       # head-object 255 → "todo snapshot dump: missing"
test_slug_from_manifest()                 # gh api contents/.netlife/fleet.json returns base64 of {"slug":"abc"} → key snapshots/abc/latest.sql.gz in aws log
test_scan_clean()                         # --scan clean.sql.gz → "ok personal data: no matches"
test_scan_dirty()                         # --scan dirty.sql.gz → "todo personal data: formie_submissions 2 e-mail, 1 phone" (the long line adds one e-mail)
test_scan_prints_counts_never_values()    # output and stderr contain neither "nordmann" nor "912"
test_read_key_from_item_not_printed()     # op returns AKIA-TEST → aws stub sees AWS_ACCESS_KEY_ID=AKIA-TEST in env; output has no "AKIA-TEST"
```

- [ ] **Step 3: Run to verify they fail**

Run: `bash tests/onboard-status.test.sh`
Expected: FAIL, script missing.

- [ ] **Step 4: Implement**

- Snapshot run: `gh run list --repo "$repo" --workflow snapshot.yml --limit 1 --json conclusion,createdAt,url`.
- Slug: `--slug`, else `.slug` from `.netlife/fleet.json` via `gh api repos/$repo/contents/.netlife/fleet.json`, else `todo snapshot dump: no slug, pass --slug`.
- Age: `aws s3api head-object --bucket netlife-craft-snapshots --key ... --endpoint-url https://fra1.digitaloceanspaces.com`; convert `LastModified` to epoch with `jq 'sub("\\.[0-9]+";"") | sub("\\+00:00$";"Z") | fromdateiso8601'` (portable).
- Keys: `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` from the item into the environment of the `aws` calls only; `AWS_DEFAULT_REGION=fra1`.
- Scan: `aws s3 cp s3://.../latest.sql.gz - | gunzip -c | awk -f scripts/pii-scan.awk`. In the awk: track the table from `INSERT INTO \`name\``; e-mail regex `[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}`; phone regex for Norwegian numbers `(\+47[ ]?)?[49][0-9]{2}[ ]?[0-9]{2}[ ]?[0-9]{3}` only inside quoted values; allow-list: domains `example.com`, `example.test`, `netlife.no`, `netlife.com`, `feed.no` and the replacement values in `scripts/scrub.sql`. Use POSIX awk only (`match` in a loop, no `gensub`).

- [ ] **Step 5: Run all tests**

Run: `for t in tests/*.test.sh; do bash "$t" || exit 1; done`
Expected: all pass.

- [ ] **Step 6: README** — "After the merge" section: what each line means, that `--scan` downloads the dump to a pipe and prints counts only. Add both files to the layout list.

- [ ] **Step 7: Commit**

```bash
git add scripts/onboard-status.sh scripts/pii-scan.awk tests/onboard-status.test.sh tests/fixtures/pii README.md
git commit -m "onboard-status: snapshot run, dump age and a personal-data scan, read only"
```

---

### Task 5: The onboard-site skill

**Files:**
- Create: `.claude/skills/onboard-site/SKILL.md`
- Create: `.claude/skills/onboard-site/conventions.md` (fleet conventions, 2-3 lines each)
- Create: `.claude/skills/onboard-site/hosts.md` (Forge, Servebolt, Craft Cloud: server steps, where each console value is, the Cloud backup template steps taken from the `craft-cloud-backup` skill and `netliferesearch/craft-cloud-remote-backups`)
- Create: `.claude/skills/onboard-site/first-preview.md` (from craft-preview's README first-run checklist)
- Create: `tests/skill.test.sh`
- Modify: `README.md` ("Onboarding a site": start with "Use `/onboard-site <owner>/<repo>` from a craft-ci checkout"; "Stays manual" points at the skill)

**Interfaces:**
- Consumes: the scripts and flags from Tasks 1-4 exactly as named there; `scripts/onboard.sh` unchanged.

- [ ] **Step 1: Write the failing test** `tests/skill.test.sh`:

```bash
test_referenced_scripts_exist()      # every `scripts/<name>` in .claude/skills/onboard-site/*.md exists
test_flags_exist_in_usage()          # every `--flag` that follows onboard-secrets.sh, onboard-status.sh or onboard.sh on the same line in the skill files appears in that script's usage line
test_frontmatter()                   # SKILL.md starts with --- and has name: onboard-site and a description: line
test_no_secret_reading_commands()    # skill files contain no "op read", "gh secret get", "cat .*server-setup", "less .*server-setup" run by Claude (the developer instruction to open the file uses the wording "open it yourself")
```

- [ ] **Step 2: Run to verify it fails**

Run: `bash tests/skill.test.sh`
Expected: FAIL, files missing.

- [ ] **Step 3: Write `SKILL.md`** following the spec's "The skill" section, stages 1-10, with these fixed rules stated at the top:
  - Never print, read back or echo a secret; never open the server-setup file; the developer opens it.
  - No SSH, SQL or Forge/Servebolt/Cloud changes against production.
  - Show what a writing step will do, and run it only after the developer says yes (onboard `--apply`, secrets `--apply`, the Renovate PR, `gh workflow run snapshot.yml`, the `preview` label).
  - Never merge a PR; never use "Update branch" on a Renovate PR.
  - Resume: every stage starts from the dry-run and `onboard-status.sh` output.
  - Feed path while `RENOVATE_PUSH_TOKEN` is in use: say it is Svale's personal token until the App is installed in Feedsystem (NLF-2907).
  - Servebolt path: say it is untested until the first Servebolt site (NLF-2893).
  - Preflight: `gh auth status`, repo admin (`gh api repos/<repo> --jq .permissions.admin`), `op whoami --account netlife.1password.com`, field names of the item via `op item get "Craft Fleet CI" --vault tek_admin --account netlife.1password.com --format json | jq -r '.fields[].label'` (labels only).
  - Renovate stage: a branch and PR on `netliferesearch/renovate` adding the repo to `repositories` in `config.js`, after a yes.
  - Description line: when to use it (onboarding a Craft site into fleet CI, checking an onboarding, resuming one).
  Put per-host detail in `hosts.md`, conventions in `conventions.md`, the preview walk in `first-preview.md`; `SKILL.md` links them at the stage that needs them.

- [ ] **Step 4: Run all tests**

Run: `for t in tests/*.test.sh; do bash "$t" || exit 1; done`
Expected: all pass.

- [ ] **Step 5: README** as listed under Files.

- [ ] **Step 6: Commit**

```bash
git add .claude/skills/onboard-site tests/skill.test.sh README.md
git commit -m "Skill: onboard-site guides a teammate through onboarding one site"
```

---

### Task 6: Acceptance on an enrolled site

Needs Svale's item `Craft Fleet CI` in tek_admin first. Read-only; run by the session, not a subagent.

- [ ] **Step 1:** `scripts/onboard.sh Feedsystem/nch --host forge` → exit 0.
- [ ] **Step 2:** `scripts/onboard-secrets.sh Feedsystem/nch --host forge` → exit 0, every name `ok`, a `renovate token` line with 2027-02-23.
- [ ] **Step 3:** `scripts/onboard-status.sh Feedsystem/nch --scan` → exit 0, `ok personal data: no matches` (a hit is a real finding for nch's scrub; report it, do not tune the allow-list to hide it).
- [ ] **Step 4:** Invoke `/onboard-site Feedsystem/nch` and walk it to the end answering "no" to every write offer; it must report nothing to do and make no change (`gh pr list -R netliferesearch/renovate`, `gh run list -R Feedsystem/nch --limit 1` unchanged).
- [ ] **Step 5:** Note in the plan what the walk found unclear; fix wording in the skill files, rerun `bash tests/skill.test.sh`, commit `Skill: wording from the nch dry walk`.
