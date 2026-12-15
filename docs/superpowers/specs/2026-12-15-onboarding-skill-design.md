# Onboarding skill and 1Password-backed secrets: design

Date: 2026-12-15. Builds on `2026-10-28-fleet-phase-2-onboarding-design.md` (onboard.sh) and the
secrets script added in e2d071c (`scripts/onboard-secrets.sh`). Where this document differs from
those, this one wins.

## Intent

Today only Svale can onboard a site into the fleet. The scripts do most of the work, but knowing
which script to run, in which order, with which flags, and what to do by hand between them lives in
Svale's head and the fleet memory. The next sites should be onboarded by others in the devops team:
senior developers who know Craft, Forge, GitHub and 1Password well, but are new to fleet CI.

Two changes get there:

1. A Claude Code skill in this repo that walks a developer through onboarding one site, choosing the
   right path for the organisation (Netlife or Feed) and the host (Forge, Craft Cloud, Servebolt),
   explaining each step briefly, and running the scripts for them.
2. Every shared key and token comes from one 1Password item in the devops team's shared vault, so
   nobody pastes a secret and the secrets step runs without prompts.

Done when a developer other than Svale can take a new site from "not in the fleet" to a clean
`onboard.sh` drift check (exit 0), a green first snapshot and a first preview, with the skill as the
only guide, and without typing or pasting any shared secret.

## Goals

- A project skill `.claude/skills/onboard-site/SKILL.md` in craft-ci, invoked as
  `/onboard-site <owner>/<repo>` from a craft-ci checkout.
- The skill picks the path from facts it can read and asks only for what it cannot:
  - organisation from the repo owner (`netliferesearch` → Netlife, `Feedsystem` → Feed);
  - host from `craft-cloud.yaml` (Craft Cloud), otherwise it asks Forge or Servebolt.
- The skill runs the existing scripts (dry run first, then `--apply` after the developer says yes),
  reads their `ok|diff|todo|note` lines and explains each `todo` in plain terms.
- The skill explains the fleet conventions at the moment they matter, in two or three lines each:
  why the snapshot uses a read-only user through an SSH tunnel, what the scrub is for and why it is
  reviewed before the first snapshot, why update PRs target `main`, why "Update branch" is never used
  on a Renovate PR, what `verify / verify` blocks.
- One 1Password item, fields named exactly as the GitHub secret or variable they fill, is the
  default source for `onboard-secrets.sh`.
- `onboard-secrets.sh` can run without a terminal: every fact it now prompts for can also be given as
  a flag, so the skill can run `--apply` itself.
- `onboard-secrets.sh` knows what the organisation already provides (organisation secrets and
  variables, the Renovate GitHub App) and sets only what is still missing on the repo.

## Non-goals

- Doing the production server steps automatically (creating the read-only MySQL user, adding the SSH
  key). The developer does these in Forge, Servebolt or the Cloud console. Forge API automation stays
  on the roadmap (ClickUp NLF-2890).
- Renovate autodiscovery by topic (NLF-2891). The skill opens the `config.js` PR in
  `netliferesearch/renovate` instead.
- Creating organisation secrets in Feedsystem. That needs an org admin.
- Updating ClickUp or the fleet notes. Those are Svale's tracking, not part of onboarding.
- Rewriting the scripts' checks inside the skill.

## Anti-goals

These would make it a failure even if it worked:

- Secret values in the conversation. The skill and Claude never print, read back or echo a secret
  value. Values travel `op read` → pipe → `gh secret set`, inside the script. Claude never opens the
  private server-setup file the script writes (it holds the generated database password); the
  developer opens it.
- Claude touching production. No SSH to a production server, no SQL against a production database,
  no Forge or Servebolt calls that change a production site.
- Changes without consent. Every step that writes (repo settings, the onboarding PR, secrets, the
  Renovate PR, dispatching a workflow) is shown first and runs only after the developer says yes.
- Logic in two places. If the skill needs a check the scripts do not have, the check goes into a
  script, and the skill reads its output.
- A skill that only works for Svale: no reliance on Svale's memory files, personal tokens or local
  paths.

## Constraints

- The scripts stay the single source of truth and keep their tests (`tests/*.test.sh`, gh and op
  stubs). `onboard.sh` is also the drift check, so it stays usable on its own.
- `onboard-secrets.sh` keeps working in a terminal for people who do not use the skill: prompts stay
  when a flag is missing and stdin is a terminal.
- A developer may have several 1Password accounts signed in. The script must name the account.
- Feedsystem blocks fine-grained PATs, and Feed repos have no organisation secrets visible today. The
  Feed path sets every shared secret per repo, `RENOVATE_PUSH_TOKEN` included.
- In `netliferesearch` the Renovate GitHub App is installed and some secrets are organisation-level
  (`SNAPSHOT_READ_KEY` and `SNAPSHOT_READ_SECRET` are visible to netliferesearch repos today). Which
  others exist is read at run time, not assumed.
- `onboard.sh` already detects organisation secrets (`repos/<repo>/actions/organization-secrets`)
  and the App (`RENOVATE_APP_CLIENT_ID` variable plus `RENOVATE_APP_PRIVATE_KEY` secret visible).
  `onboard-secrets.sh` uses the same rules so both scripts agree.
- Reading organisation secrets needs repo admin. The developer needs admin on the site repo anyway
  (branch protection, secrets).

## Approaches

Three ways were considered.

- **A. Skill on top of the existing scripts, plus small script changes (chosen by Svale).** The skill
  orchestrates and explains; the scripts gain a default 1Password item, flags for prompted facts and
  organisation awareness. Logic stays in tested bash, the skill is the guide.
- B. A new orchestrator script chaining everything, with the skill as narrator. One command, but
  more bash to own, and pauses and explanations fit poorly in a script.
- C. The skill does the work with `gh` and `op` directly and drops the scripts. Flexible, but the
  logic lives in two places and drifts, and `onboard.sh` has to stay as the drift check anyway.

## The 1Password item

One item in the `tek_admin` vault of the Netlife account (`netlife.1password.com`), named
`Craft Fleet CI` (Svale creates it and moves the values in; the old items can stay for history).
Field labels are the exact GitHub names, so the reference is always
`op://tek_admin/Craft Fleet CI/<NAME>`:

| Field | Kind | Used by |
| --- | --- | --- |
| `FORGE_API_TOKEN` | secret | previews |
| `PREVIEW_BASIC_AUTH_PASSWORD` | secret | previews |
| `SNAPSHOT_READ_KEY`, `SNAPSHOT_READ_SECRET` | secret | verify, previews |
| `SNAPSHOT_WRITE_KEY`, `SNAPSHOT_WRITE_SECRET` | secret | nightly snapshot |
| `RENOVATE_PUSH_TOKEN` | secret | Feed repos only (no App) |
| `FORGE_ORG`, `FORGE_PREVIEW_SERVER_ID` | variable | previews |

`PREVIEW_SECRET`, `SOURCE_DB_PASSWORD` and `SOURCE_SSH_KEY` are generated per site and stored
nowhere else, as today. The DigitalOcean details Svale offered to add are covered by the four
`SNAPSHOT_*` fields; nothing else from DigitalOcean is needed for onboarding.

## Script changes

`scripts/onboard-secrets.sh`:

- Default source: `FLEET_OP_ITEM` defaults to `op://tek_admin/Craft Fleet CI`, and `op` calls pass
  `--account "${FLEET_OP_ACCOUNT:-netlife.1password.com}"`. Both environment variables still override.
  If the item cannot be read (not signed in, no vault access), the script says so once and falls back
  to today's behaviour (prompt in a terminal, `todo` otherwise).
- Variables `FORGE_ORG` and `FORGE_PREVIEW_SERVER_ID` come from the item; `--like <repo>` stays as a
  fallback and wins when given.
- Organisation awareness: a name visible as an organisation secret or variable is reported
  `ok ... organisation` and not set on the repo. `RENOVATE_PUSH_TOKEN` joins the shared set and is set
  only when the App is not visible, with the same rule as `onboard.sh`.
- Flags for the asked facts: `--db-host`, `--db-name`, `--db-user`, `--ssh-host`, `--ssh-user`.
  Without a terminal and without the flag, the script reports `todo` for that name and does not
  hang.
- Servebolt: default `--ssh-user` is left empty (Servebolt site users are per site), and the
  server-setup file gives the SQL form plus where Servebolt's control panel adds an SSH key. The
  builder confirms the Servebolt specifics against the first Servebolt site (NLF-2893); until then the
  skill tells the developer this path is untested.
- Output: the server-setup file's path stays the last `note` line, so the skill can point at it
  without opening it.

`scripts/onboard.sh`: no behaviour change. Its "Stays manual" list in the README is updated to point at
the skill.

Tests: extend `tests/onboard-secrets.test.sh` (stubs exist for gh and op) for the default item and
account, organisation secrets skipped, App present or absent for `RENOVATE_PUSH_TOKEN`, each new flag,
and no-terminal runs reporting `todo` instead of waiting.

## The skill

Location `.claude/skills/onboard-site/SKILL.md`, with any long reference text (the per-host server
steps, the first-preview checklist) in files beside it. It runs from a craft-ci checkout; the scripts
are called by relative path.

Flow, one stage at a time; the skill says where it is and what is next:

1. **Preflight.** `gh auth status`, admin on the repo, `op whoami --account netlife.1password.com` and a
   read of the item's field names (never values). Missing pieces are explained with the fix, and the
   skill stops if `gh` or repo admin is missing. Without 1Password access it continues and says which
   secrets will need someone else.
2. **Path.** Organisation from the owner, host from the repo or by asking, `develop` branch probed
   by `onboard.sh`. The skill states the path it took in one line.
3. **Survey.** Dry runs of `onboard.sh` and `onboard-secrets.sh`; the skill groups the output into
   "the scripts will do this", "you need to do this" and "already fine".
4. **Repo files and settings.** After a yes, `onboard.sh --apply`: settings, fleet files on
   `netlife/fleet-onboarding`, the PR. Then the two site-specific files:
   - `composer.json` `require.php` matching `config.platform.php` (the skill proposes the line in the
     onboarding PR);
   - `.netlife/scrub.sql`: the skill reads the site's `config/project` for sections, fields and
     plugins that hold personal data (forms, users' custom fields, orders, contact entries) and drafts
     the site-specific scrub for the developer to review. The shared `scripts/scrub.sql` is explained,
     not changed.
5. **Secrets.** After a yes, `onboard-secrets.sh --apply` with the facts as flags (the skill asks the
   developer for the production server's SSH host and user and the database name). Then it tells the
   developer to open the server-setup file themselves and do its steps in Forge or Servebolt. For
   Craft Cloud the skill asks for the console IDs and the client vault reference for the signing key
   instead, following its Cloud reference file.
6. **Renovate.** After a yes, a PR on `netliferesearch/renovate` adding the repo to `repositories` in
   `config.js`. Netlife: the skill asks the developer to confirm the App installation includes the
   repo (it cannot read that without org admin) and gives the settings link. Feed:
   `RENOVATE_PUSH_TOKEN` was set in stage 5. The `renovate.json` on the site comes from Renovate's
   onboarding PR, which the skill explains (base branch `main`, `baseBranchPatterns` when the default
   branch is `develop`).
7. **Merge and first snapshot.** The developer merges the onboarding PR (the skill does not merge).
   If `onboard-status.sh` reports no green snapshot yet, the skill dispatches the snapshot workflow
   after a yes (`gh workflow run snapshot.yml`) and watches it. Then `onboard-status.sh` checks the
   uploaded dump for personal data (download with the read key into a temp directory, counts per table
   only, never matched values). Hits mean the scrub needs another round before previews are used.
8. **First preview.** The skill asks the developer to pick an open PR (or opens a trivial one), adds
   the `preview` label after a yes, and walks craft-preview's first-run checklist (site URLs per site
   from `fleet.json`, admin login, images).
9. **Confirm host deploys from `main`.** A question to the developer with where to look per host.
10. **Drift check.** `onboard.sh` without `--apply`; exit 0 ends the onboarding. The skill sums up
    what was done, the PRs opened, and anything left `todo`.

The skill can be resumed: each stage starts from the dry run output, so running it again on a half
onboarded site picks up where it stopped.

Tone: short, plain explanations aimed at a senior developer; no fleet jargon without a one-line
definition the first time.

## Testing

- Script changes: the extended `tests/onboard-secrets.test.sh`, run with the rest of `tests/`.
- Skill: a dry walk on an enrolled site (Feedsystem/nch) must find nothing to do and change nothing.
  Then a real onboarding by a teammate on the next site, with Svale available but not driving; their
  notes on where the skill was unclear go back into the skill.

## Left to the builder

- Exact wording and structure of `SKILL.md`, split into reference files where it gets long.
- The personal-data grep's patterns and allow-list (craft-ci's own addresses, `example.com`, the
  scrub's replacement values).
- How the skill decides a PR to preview in stage 8.
- README updates.

## Decisions from the review round (15 Dec)

- **Personal tokens, for now.** `RENOVATE_PUSH_TOKEN` is Svale's classic PAT (expires 2027-02-23) and
  goes into the shared item as is. The preflight reads the item's expiry field and warns from 30 days
  before. Before a second person onboards a Feed site, the Renovate GitHub App is installed in
  Feedsystem as well (extends NLF-2907), and the Feed path then works like Netlife's: no
  `RENOVATE_PUSH_TOKEN`. The skill's Feed path says so while the token is still in use.
- **Craft Cloud is in v1.** `onboard-secrets.sh --host cloud` gains flags for
  `CRAFT_CLOUD_PROJECT_ID`, `CRAFT_CLOUD_ENVIRONMENT_ID` and `CRAFT_CLOUD_USE_ASSET_CDN` (plain IDs and
  a flag, read from the Cloud console by the developer), and `--signing-key-ref op://...` for
  `CRAFT_CLOUD_SIGNING_KEY`, normally a field in the client's own vault. The database source follows
  `onboard.sh`'s rule: `DB_*` when the site has `backup-database.yml`, `SOURCE_DB_*` otherwise, with
  values as flags or `op://` references. The steps of the `craft-cloud-backup` skill that onboarding
  needs (where the values are in the Cloud console, the backup template) are written into the skill's
  Cloud reference file, so nothing depends on a skill only Svale has installed. The done criterion's
  "no shared secret typed" holds; per-site Cloud IDs are read from the console.
- **Vault access.** Everyone who will onboard sites has access to `tek_admin`. The fallback when the
  item cannot be read stays short: one message naming the vault and the item.
- **Status after merge (my call).** Stages 7 to 9 get their facts from a new read-only script,
  `scripts/onboard-status.sh <owner>/<repo>`, in the same `ok|todo|note` format, with tests: latest
  snapshot run green, `snapshots/<slug>/latest.sql.gz` present and its age, and the personal-data scan
  (counts per table, never values; patterns and allow-list left to the builder). So the dry walk on
  nch finds nothing to do, and no check lives only in the skill. Whether the first preview was made
  stays a question to the developer, because a preview leaves no lasting trace once the PR closes.
