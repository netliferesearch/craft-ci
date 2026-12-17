---
name: onboard-site
description: Use when onboarding a Craft site into fleet CI, checking how far an onboarding has come, or resuming one that stopped halfway. Invoked as /onboard-site <owner>/<repo> from a craft-ci checkout.
argument-hint: <owner>/<repo>
---

# Onboard a site into the fleet

You guide a developer through bringing one Craft site repo into the fleet, using the scripts in this
repo. The developer knows Craft, Forge, GitHub and 1Password well but is new to fleet CI, so explain
each fleet term in a sentence the first time it comes up, and keep explanations to two or three
lines. Fleet conventions are in [conventions.md](conventions.md), per-host server steps in
[hosts.md](hosts.md), and the first preview in [first-preview.md](first-preview.md). Read those
files at the stage that names them.

The argument is the repo, `<owner>/<repo>`. If it is missing, ask for it. Run every command from the
root of the craft-ci checkout, since the scripts are called by relative path.

## Rules that hold in every stage

- Never print, read back or echo a secret value. Secrets travel from 1Password to GitHub inside
  the scripts, through a pipe. Do not read a 1Password field value yourself, and do not try to read
  a GitHub secret's value.
- Never open the server-setup file that `scripts/onboard-secrets.sh --apply` writes. It holds the
  generated database password. Give the developer its path and ask them to open it themselves.
- Do not touch production: no SSH to a production server, no SQL against a production database, and
  no Forge, Servebolt or Craft Cloud changes. The developer does the server steps.
- A step that writes is shown first and runs only after the developer says yes. The writing steps
  are `scripts/onboard.sh --apply`, `scripts/onboard-secrets.sh --apply`, the Renovate PR, pushing
  any branch, `gh workflow run snapshot.yml`, creating or adding the `preview` label, and any other
  `gh` call that changes a repo. Say in one or two lines what it will change, then wait.
- Never merge a PR (the developer merges), and never press or suggest GitHub's "Update branch" on a
  Renovate PR (see [conventions.md](conventions.md)).
- Shell variables do not survive from one of your tool calls to the next. When a stage needs a
  temporary clone, run `mktemp -d` once, note the absolute path it prints, and write that literal
  path into every later command. This file shows those paths as `<site-clone>` and
  `<renovate-clone>`. Before any git write in a clone (commit, push, new branch), run
  `git -C <path> rev-parse --show-toplevel` and check that it prints the clone's path and not the
  craft-ci checkout.
- The scripts hold the checks. Read their lines; if a check you need is missing, tell the developer
  and suggest it as a change to the script rather than working it out with `gh` in the conversation.
- Organisation path: `netliferesearch` is Netlife, `Feedsystem` is Feed. Any other owner is outside
  the fleet; stop and say so.
- Feed path: while the Renovate GitHub App is not installed in Feedsystem, each Feed repo gets
  `RENOVATE_PUSH_TOKEN`, and that token is Svale's personal classic token. Say this when the Feed
  path sets it, and that the App install in Feedsystem (ClickUp NLF-2907) will remove the need.
- Servebolt path: say at the start that it is untested until the first Servebolt site is onboarded
  (ClickUp NLF-2893), and ask the developer to note anything that differs from
  [hosts.md](hosts.md).

## Fleet terms

Use these definitions the first time each term appears:

- **Fleet**: the Craft sites that share craft-ci's workflows, Renovate's update PRs and previews.
- **verify**: the required check `verify / verify`. It boots the site in DDEV on a scrubbed copy of
  production, runs migrations and project config, and crawls pages. Update PRs merge only when it
  is green.
- **Snapshot**: a nightly job that dumps production through an SSH tunnel with a read-only database
  user, scrubs the copy and uploads it to the snapshot bucket. verify and previews start from it.
- **Scrub**: SQL that removes personal data from the copy before upload: the shared
  `scripts/scrub.sql`, then the site's own `.netlife/scrub.sql`.
- **Preview**: a temporary Forge site for a PR with the `preview` label, built from the snapshot.
- **Drift check**: `scripts/onboard.sh` without `--apply`. Exit 0 means the site matches the fleet.

## Reading the script output

Every script prints lines of the form `ok|diff|todo|note <check>: <detail>`.

| Prefix | Meaning |
| --- | --- |
| `ok` | fine, or just fixed by `--apply` |
| `diff` | differs from the fleet standard; `--apply` fixes it where it can |
| `todo` | work for a person, or a state the script could not read |
| `note` | something to confirm; never changes the exit code |

Exit 0 means nothing is missing, 1 that something is, 2 a usage error. Explain each `todo` in plain
terms: what it is, why the fleet needs it, and who does it. Do not paste the whole output back; group
it as described in stage 3.

## Starting and resuming

The skill can be run again on a half-onboarded site. Every stage begins from the scripts' current
output, never from memory of an earlier run, so a second run finds what is already done and picks up
at the first stage that still has work. Tell the developer at each stage where you are (for example
"Stage 5 of 10: secrets") and what comes next.

On a resumed run, do stages 1 to 3 as usual, then also run `scripts/onboard-status.sh <owner>/<repo>`.
Open work is a `diff` or `todo` line, and nothing else. Each one belongs to a stage; start at the
earliest stage that has one:

| Open line | Stage |
| --- | --- |
| `diff` or `todo` on `topic`, `auto-merge`, `protection`, `dependabot alerts` or `actions create PRs`; `diff` on `manifest`, `files`, a `caller` or `legacy preview config`; `todo` on `php requirement`, `ddev database`, `preview database`, `scrub` or `preview caller` | 4 |
| `todo files` (the repo's file state could not be read) | 1 |
| `todo secret ...` from either script, `todo renovate token`, `todo database`, `todo variable FORGE_ORG` or `todo variable FORGE_PREVIEW_SERVER_ID` | 5 |
| `todo secrets` (the repo's secrets could not be listed: check the developer's permissions), `note 1password` (the shared item cannot be read) | 1 |
| `todo renovate` (when it names an open PR, that PR only needs merging) | 6 |
| `todo snapshot run`, `todo snapshot dump`, `todo personal data` | 7 |
| `todo preview label` | 8 |

The drift check reads the default branch, so while the onboarding PR is open its file lines stay
`diff` and its `files` line names the PR. Stage 4 is then done up to the merge: carry on from stage 5,
and come back to the merge in stage 7.

`note` lines are reminders, never open work, and some always appear (`note app`, `note deploy`, and
`note pr` while the onboarding PR is open). Each is settled by asking the developer:

- `note app`: on the Netlife path, the Renovate App's installation includes the repo (stage 6).
- `note deploy`: production deploys from `main` (stage 9).
- `note preview caller` and `note preview label`: the manifest has no `preview` block, so the site has
  no previews. Ask whether that is intended (stage 4).
- The first preview worked (stage 8), when the site has previews. No line records it.

The onboarding is complete when the drift check and `scripts/onboard-status.sh` both exit 0 (no
`diff` or `todo`) and the developer has confirmed the points above. A resumed run's
`scripts/onboard-status.sh` runs without `--scan`, so also check that the stage 7 scan was clean or
that its hits were reviewed and the outcome recorded. Then go to stage 10.

## Stage 1: Preflight

Run these and report each result in one line:

```bash
command -v gh op jq aws openssl ssh-keygen
gh auth status
gh api repos/<owner>/<repo> --jq .permissions.admin
op whoami --account netlife.1password.com
op item get "Craft Fleet CI" --vault tek_admin --account netlife.1password.com --format json | jq -r '.fields[].label'
```

The last command prints field labels only. Run it exactly as written, with the `jq` filter, so no
value reaches the terminal.

- A tool missing from the `command -v` output: stop and give the install command. On macOS,
  `brew install gh jq awscli openssl` and `brew install --cask 1password-cli`; `ssh-keygen` ships with
  macOS and with the OpenSSH client package on Linux.
- `gh` not logged in: stop and give the fix (`gh auth login`).
- `admin` not `true`: stop. The developer needs admin on the site repo for branch protection, secrets
  and reading the organisation's secret names. An owner of the repo can grant it.
- `op` not signed in to `netlife.1password.com`: continue, and say that the shared secrets in stage 5
  will then need someone with access to the `tek_admin` vault (`op signin --account
  netlife.1password.com` fixes it if the developer has access).
- The labels should include `FORGE_API_TOKEN`, `PREVIEW_BASIC_AUTH_PASSWORD`, `SNAPSHOT_READ_KEY`,
  `SNAPSHOT_READ_SECRET`, `SNAPSHOT_WRITE_KEY`, `SNAPSHOT_WRITE_SECRET`, `RENOVATE_PUSH_TOKEN`,
  `RENOVATE_PUSH_TOKEN_EXPIRES`, `FORGE_ORG` and `FORGE_PREVIEW_SERVER_ID`. Name any that are missing;
  the secrets script will report those secrets as `todo`.
- The expiry of `RENOVATE_PUSH_TOKEN` is not read here. On the Feed path the secrets dry run in stage
  3 reports it as `note renovate token` (or `todo renovate token` within 30 days of expiry), and you
  point it out then.

## Stage 2: Path

The organisation comes from the owner (see the rules above). The rest comes from the drift check's
dry run, which only reads:

```bash
scripts/onboard.sh <owner>/<repo>
```

- Host: the block of file lines ends with `host=<host> backup=<yes|no>`, and `host=cloud` means the
  repo has `craft-cloud.yaml`. If the script exits 2 saying it cannot tell the host, ask the developer
  whether production runs on Forge or Servebolt. From here on, pass the host as `--host <host>` to
  both onboarding scripts.
- `backup=yes` means a Cloud site already has the off-site backup workflow (see
  [hosts.md](hosts.md)).
- Default branch, needed in stages 4, 6 and 7:
  `gh repo view <owner>/<repo> --json defaultBranchRef --jq .defaultBranchRef.name`.

State the path in one line, for example "Feed, Forge, default branch develop".

## Stage 3: Survey

Run both dry runs; neither changes anything.

```bash
scripts/onboard.sh <owner>/<repo> --host <host>
scripts/onboard-secrets.sh <owner>/<repo> --host <host>
```

If `scripts/onboard.sh` says the slug is not valid, ask the developer for a short slug (lowercase
letters and digits, starting with a letter, at most 12 characters) and add `--slug <slug>` to every
`scripts/onboard.sh` call.

Group the lines of both runs into three lists and show them:

1. The scripts will do this: `diff` lines and the `todo` lines that say `--apply` reads, generates or
   copies the value.
2. You need to do this: the remaining `todo` lines, each with one line of explanation.
3. Already fine: a count of `ok` lines, with names only if the developer asks.

Notes to point out here: `note renovate token` gives the expiry of the Feed push token (a `todo`
within 30 days of expiry means a new token is needed before onboarding a Feed site), and
`note app config` says whether the Renovate GitHub App covers the repo.

## Stage 4: Repo files and settings

`scripts/onboard.sh --apply` sets the repo topic, auto-merge, branch protection on `main` (requiring
`verify / verify`), Dependabot alerts and Actions-created PRs, writes the fleet files on the branch
`netlife/fleet-onboarding`, and opens the PR "Adopt craft-ci fleet configuration". It sets no secrets.

The site-specific files belong in the same PR, so prepare them in a local clone first and let
`scripts/onboard.sh` push the branch. Make the clone once: run `mktemp -d`, note the printed path, and
use `<that path>/site` as `<site-clone>` from now on.

```bash
gh repo clone <owner>/<repo> <site-clone> -- -q
```

Then put the clone on the onboarding branch. Which commands depends on the dry run:

- The dry run showed an open onboarding PR (a `note pr: merge ...` line). Continue its branch:

  ```bash
  git -C <site-clone> fetch -q origin netlife/fleet-onboarding
  git -C <site-clone> switch -q -c netlife/fleet-onboarding FETCH_HEAD
  ```

- There is no onboarding PR yet. Start the branch from `main`, whatever the default branch is:

  ```bash
  git -C <site-clone> switch -q -c netlife/fleet-onboarding origin/main
  ```

Work through the lines that belong to the files, showing each change as a diff for the developer to
accept:

- PHP requirement (`php requirement` line). `composer.json` must name PHP in `require`, matching
  `config.platform.php`; see [conventions.md](conventions.md). Propose the exact line the script
  suggests. Changing `require` changes the lock file's content hash, so ask the developer to run
  `composer update --lock` in the clone, and commit both files.
- DDEV database (`ddev database` line). The snapshot and verify run production's database engine,
  which the manifest names in its `database` block; without one it is MySQL 8.0. Ask the developer
  which engine and version production runs. For MariaDB, add
  `"database": {"type": "mariadb", "version": "<major.minor>"}` to the manifest (like the `preview`
  block, after the first `--apply` on a new onboarding, then `--apply` again). `.ddev/config.yaml`
  then needs the same `type` and `version` under `database`; the line's `todo` names them. If this
  changes the database type or version, everyone needs a fresh local import after it lands; say so.
  A MariaDB site has no previews (`preview database` line), since the preview server runs MySQL.
- Site scrub (`scrub` line). Draft `.netlife/scrub.sql`; see "Drafting the scrub" below.
- Previews (`preview caller` line, and `preview label` from the drift check). A site has previews
  when `.netlife/fleet.json` has a `preview` block; without one both lines are `note` lines. Ask the
  developer whether the site should have previews; most fleet sites do. If yes, add `"preview": {}`
  to the manifest (an empty block takes craft-preview's defaults). `scripts/onboard.sh --apply` writes
  the manifest only when it is missing, so on a new onboarding add the block after the first
  `--apply` and run `--apply` again to push it. craft-preview builds previews through its own caller,
  which the onboarding scripts do not write, so also copy craft-preview's example onto the branch:

  ```bash
  mkdir -p <site-clone>/.github/workflows
  gh api repos/netliferesearch/craft-preview/contents/examples/client-repo/.github/workflows/preview.yml --jq .content | base64 -d > <site-clone>/.github/workflows/preview.yml
  ```
- Craft Cloud backup template. For a Cloud site with `backup=no`, ask whether it should have the
  off-site backup template before the fleet files are written; the snapshot caller depends on it.
  See the Craft Cloud section of [hosts.md](hosts.md).

Check the clone with `git -C <site-clone> rev-parse --show-toplevel`, then commit the accepted changes
there (a local commit, nothing pushed). Run the dry run against the clone so the developer sees the
result, then ask for a yes and apply:

```bash
ONBOARD_CHECKOUT=<site-clone> scripts/onboard.sh <owner>/<repo> --host <host>
ONBOARD_CHECKOUT=<site-clone> scripts/onboard.sh <owner>/<repo> --host <host> --apply
```

The `--apply` run pushes the branch with your commits and the fleet files and prints the PR URL. Give
the developer that URL.

### Drafting the scrub

The shared `scripts/scrub.sql` runs on every site: it anonymises users and empties sessions, tokens,
the queue, credential tables and user search keywords. Explain it in two lines; never change it for
one site. The site's `.netlife/scrub.sql` runs right after it on the same throwaway copy and covers
what this site adds. verify and previews put the snapshot on CI runners and preview servers, and the
scrub is what keeps personal data off them, so the developer reviews it before the first snapshot
runs.

Read the site's `config/project` in `<site-clone>`:

- `project.yaml` plugins: form plugins (Formie: `formie_submissions`, `formie_sentnotifications`,
  `formie_payments`; Freeform: its submission tables), Commerce (orders, customers, addresses),
  social login and OAuth plugins (`auth_oauth_tokens`), newsletter and CRM integrations.
- Sections whose entries are sign-ups, registrations, applications or messages.
- Fields on users and on such sections that hold names, e-mail, phone, addresses or free text about a
  person.

Write a file that starts with a comment block naming each table or section, what personal data it
holds and why it is removed or kept, then the statements. Delete Craft elements through the
`elements` table so the foreign keys cascade, and guard tables that may not exist with the
`information_schema` pattern used in `scripts/scrub.sql`. Tell the developer which parts are guesses
from the config and need checking against the real tables. If they want to try it, suggest running it
on their local DDEV copy after `ddev snapshot`, and restoring that snapshot afterwards.

## Stage 5: Secrets

Run the dry run again if anything changed, then collect the facts the script needs as flags. Ask the
developer; these are plain facts, not secrets. [hosts.md](hosts.md) says where each one is per host.

- Forge and Servebolt: `--ssh-host`, `--ssh-user` (Servebolt has no default), `--db-name`, and
  `--db-host` or `--db-user` only when the defaults (`127.0.0.1`, `snapshot_<repo name>`) do not fit.
- Craft Cloud: `--cloud-project-id`, `--cloud-environment-id`, `--cloud-asset-cdn true|false`,
  `--signing-key-ref op://...`, `--db-host`, `--db-name`, `--db-user` and `--db-password-ref op://...`.
  While the onboarding PR is open, also pass `--ref netlife/fleet-onboarding`, so the script looks for
  the backup workflow on that branch and a template added in stage 4 gives `DB_*` names, matching the
  snapshot caller. The two references point at fields the developer keeps in the client's vault. If a
  value is not in 1Password yet, the developer adds it there first; never ask them to paste a secret
  into the conversation.

Show the full command, then run it after a yes. For example:

```bash
scripts/onboard-secrets.sh <owner>/<repo> --host forge --ssh-host <ip> --ssh-user forge --db-name <database> --apply
scripts/onboard-secrets.sh <owner>/<repo> --host cloud --ref netlife/fleet-onboarding --cloud-project-id <uuid> --cloud-environment-id <uuid> --cloud-asset-cdn true --signing-key-ref op://<vault>/<item>/<field> --db-host <host> --db-name <name> --db-user <user> --db-password-ref op://<vault>/<item>/<field> --apply
```

The shared secrets come from the `Craft Fleet CI` item; a name the organisation already provides is
reported `ok ... organisation` and left alone. On the Feed path, say what `RENOVATE_PUSH_TOKEN` is
(see the rules above).

Forge and Servebolt only: the last line, `note server setup: ...`, names a private file with two
steps for the production server: create the read-only MySQL user and add the SSH public key. Give the
developer the path and say: "Please open it yourself; it holds the database password, so I will not
open it." Walk them through the host's steps in [hosts.md](hosts.md) without the values, and ask them
to delete the file when both steps are done. Wait for them to confirm.

Run the dry run once more and explain any `todo` that is left.

## Stage 6: Renovate

Renovate is the bot that opens the update PRs. A self-hosted runner in `netliferesearch/renovate`
works through the repos listed in `config.js`, so the site has to be added there.

The drift check's `renovate` line says whether the repo is listed. If its `todo` names an open PR on
`netliferesearch/renovate`, the change exists already: do not push another, and tell the developer
that PR only needs a review and a merge. Otherwise prepare the change on a fresh clone (a local copy
may be stale). Run `mktemp -d` once, note the path, and use `<that path>/renovate` as
`<renovate-clone>`:

```bash
gh repo clone netliferesearch/renovate <renovate-clone> -- -q
git -C <renovate-clone> switch -q -c add-<repo> origin/main
```

Add `'<owner>/<repo>'` to the `repositories` array in `<renovate-clone>/config.js`, in the same style
as the entries already there, and show the diff. After a yes, check the clone with
`git -C <renovate-clone> rev-parse --show-toplevel`, then commit, push the branch and open the PR:

```bash
git -C <renovate-clone> commit -qam "Add <owner>/<repo> to repositories"
git -C <renovate-clone> push -q -u origin add-<repo>
gh pr create --repo netliferesearch/renovate --head add-<repo> --title "Add <owner>/<repo>" --body "Onboarding <owner>/<repo> into the fleet."
```

If the push is refused, show the developer the error before drawing a conclusion, and check access
with `gh api repos/netliferesearch/renovate --jq .permissions.push`. With `false`, someone with write
access has to push the diff. With `true`, the cause is something else (a branch of that name already
exists, a branch rule, authentication), and the error says which.

- Netlife: Renovate pushes with the GitHub App. Ask the developer to confirm that the App's
  installation includes the repo (Organization settings, GitHub Apps; it needs an org owner if the
  installation is limited to selected repos). The scripts cannot read that without org admin.
- Feed: `RENOVATE_PUSH_TOKEN` was set in stage 5. Repeat the note about the personal token.

After the PR is merged and the runner has run, Renovate opens a "Configure Renovate" PR on the site
that adds `renovate.json`. Explain what the developer should check before merging it: the update
PRs target `main`, and a site whose default branch is `develop` needs `baseBranchPatterns`; see
[conventions.md](conventions.md).

## Stage 7: Merge and first snapshot

The developer merges the onboarding PR; you do not. Before that, explain what `verify / verify` does
on it (see [conventions.md](conventions.md)).

The first verify can fail at the step "Fetch snapshot", because no dump exists until the snapshot
workflow has run once, and GitHub starts a dispatched workflow only when the file is on the default
branch, which happens after the merge. If verify is red for that reason alone, say so and let the
developer decide whether to merge with their admin override. Any other red step needs fixing first.

After the merge, check the state:

```bash
scripts/onboard-status.sh <owner>/<repo>
```

If it reports `todo snapshot run: none yet` (or a failed run that has since been fixed), offer to start
the workflow. Make sure the server steps from stage 5 are done first, or the run fails at the tunnel or
the login.

On a site whose default branch is `develop`, `snapshot.yml` reaches `develop` only through the
back-merge that runs after the merge to `main`, and until then GitHub will not dispatch it. Check that
the back-merge ran green after the merge:

```bash
gh pr view <onboarding PR number> --repo <owner>/<repo> --json mergedAt
gh run list --repo <owner>/<repo> --workflow backmerge.yml --limit 3 --json databaseId,createdAt,conclusion
```

Only a run whose `createdAt` is after `mergedAt` counts; if there is none yet, wait and list again. If
it failed on a conflict, the developer resolves the "Back-merge main" PR before the snapshot can be
dispatched.

Note the current time, then, after a yes:

```bash
gh workflow run snapshot.yml --repo <owner>/<repo> --ref main
```

A few seconds later, find the run you started. Take it only if its `createdAt` is after the time you
noted; otherwise wait and list again.

```bash
gh run list --repo <owner>/<repo> --workflow snapshot.yml --event workflow_dispatch --limit 1 --json databaseId,createdAt
gh run watch <run id> --repo <owner>/<repo> --exit-status
```

When the run is green, scan the uploaded dump for personal data:

```bash
scripts/onboard-status.sh <owner>/<repo> --scan
```

The scan prints counts per table, never values. A `todo personal data` line means: review this
table. It does not prove the scrub missed something. On Craft 5, `elements_sites` holds field content as
JSON, so published contact addresses and the site's own domain count as hits, and `searchindex` mirrors
that content. A `note personal data: projectconfig` line is the committed `config/project` YAML and
needs a look only when the developer suspects a real person's address in it.

The developer looks at the matching values themselves, outside this conversation: import the snapshot
into their own DDEV and run a query they write and run themselves, so Claude never sees the values.
They then conclude one of two things:

- The values are personal data: extend `.netlife/scrub.sql` ("Drafting the scrub" in stage 4) in a new
  PR, then run the snapshot and the scan again before anyone uses previews.
- The values are published or system content: record that in the header comment of
  `.netlife/scrub.sql`, so the next reviewer knows the hit was looked at.

Never suggest blanking published content wholesale to silence a hit. A failed run: read the log with
`gh run view <run id> --repo <owner>/<repo> --log-failed` and explain the failing step.

## Stage 8: First preview

If the site has no previews (`note preview ...` lines, and the developer confirmed that in stage 4),
skip this stage. Otherwise follow [first-preview.md](first-preview.md). The drift check's
`preview caller` and `preview label` lines say whether the caller and the label are in place. Whether
a preview was made leaves no lasting trace, so ask the developer to confirm when it is done.

## Stage 9: Host deploys from main

Update PRs merge into `main`, so production must deploy from `main`. Ask the developer to confirm it,
and tell them where to look for their host (the "Deploys from main" part of [hosts.md](hosts.md)).

## Stage 10: Drift check

```bash
scripts/onboard.sh <owner>/<repo> --host <host>
scripts/onboard-status.sh <owner>/<repo>
```

Add `--slug <slug>` to the first command if stage 3 needed it. Exit 0 from the drift check ends the
onboarding. Sum up for the developer: the path taken, what was changed, the PRs opened (onboarding,
Renovate, scrub follow-ups) and their state, and every `todo` or `note` still open with who should
act on it.
