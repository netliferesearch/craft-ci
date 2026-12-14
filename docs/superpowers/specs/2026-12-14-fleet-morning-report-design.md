# Fleet morning report: an agent that reads the night's runs

Date: 2026-12-14. Status: draft for Svale's review.

## Background

Every night the fleet runs Snapshot and the preview sweep on each site, and Renovate opens or rebases
PRs that Verify and craft-preview then test. Today a person finds out what failed by asking, and the
diagnosis is done by hand. Between 30 Nov and 14 Dec that happened five times, with five different
kinds of cause:

| Date | Failure | Cause | Fix lived in |
| --- | --- | --- | --- |
| 30 Nov | Snapshot upload, `SignatureDoesNotMatch`; Forge 401 | wrong secret values | repo secrets (human) |
| 30 Nov | Verify, Vite dev server ping | craft-ci glued a line onto `.env` | craft-ci, then `v1` |
| 1 Dec | Verify on nfi #242, `Twig\Markup::$safeStrategies` | Twig 3.31 with CKEditor below 5.10 | a separate PR on the site |
| 1 Dec | Verify on nfi #244, HTTP 618 on the DDEV download | transient | a re-run |
| 14 Dec | Verify and preview on nfi #252, stale `composer.lock` | `league/csv` 9.31 needs PHP 8.3 | the Renovate preset |

This spec covers the first step of the plan agreed on 14 Dec: a read-only agent that reports each
morning. It folds in the fleet audit (phase 3 of the fleet design, NLF-2888). Later steps, each with
a spec of its own: retry on transient failures (NLF-2916) and a steward that opens fix PRs (NLF-2887).

## Goals

1. One short message each morning that says what ran, what failed and why, so nobody has to ask.
2. Every failure gets a class from a fixed list, a one-line cause and a suggested next action.
3. The same facts can be stored in haven2 later without changing the agent's output.
4. Two weeks of reports show whether the classes and diagnoses are good enough to build the steward on.

## Non-goals

- Changing anything. The agent does not re-run jobs, push, comment on PRs, merge or touch secrets.
- Merge decisions. Branch protection and Renovate's automerge stay the only gates, as in the pilot spec.
- Replacing GitHub as the place to read logs. The report links to runs.
- The haven2 view itself. That is built in the haven2 repo against the contract below.

## The agent

**Runtime.** A Claude Tag scheduled job in the Slack channel `#devops`, daily at 09:30 Europe/Oslo.
Renovate's second run starts around 08:40 Oslo time and the Verify runs it triggers finish within ten
minutes. The job is created by a message to `@Claude` in the channel, belongs to the channel, and posts
there as Claude's own service identity. It reads GitHub through the Claude GitHub App as granted to the
channel, so no personal token or Slack connector is involved. The first plan, a scheduled cloud agent
on Svale's account, was dropped because its only way to post to Slack is the personal Slack connector,
which asks for read access to every channel. A move to a GitHub Actions workflow in craft-ci stays
possible later (NLF-2907).

**Fleet.** Version one names the three sites in the prompt: Feedsystem/nch, Feedsystem/nfi and
Feedsystem/arendalsuka-system, attached to the channel read-only on 14 Dec. `netliferesearch/renovate`
is left out, because attaching it required push credentials. Renovate's health is read from the sites
instead: activity on `renovate/*` branches and the state of open Renovate PRs. Later the list comes from
the `netlife-fleet` topic.

**Window.** Runs created in the last 24 hours. The agent also reads the 24 hours before that, only to
tell a new failure from one that repeats.

**What it reads, per repo.**

- Workflow runs: workflow, event, branch, conclusion, link.
- For each failed run: the failed step and the log of that step.
- For a failed run on a PR: the PR title, the packages it changes, and Renovate's "Artifact update
  problem" section when present.
- Open PRs with the `renovate` label: age and mergeable state.
- Audit facts the API gives for free: the age of the latest successful Snapshot run (older than 36
  hours is a failure), and whether Renovate ran.

**What it writes.** The posts in `#devops` described below. Nothing else.

## Failure classes

| Class | Meaning | Typical signal | Next action |
| --- | --- | --- | --- |
| `transient` | Infrastructure outside our control | HTTP 5xx or 6xx on a download, runner lost | re-run |
| `upstream` | A new package version breaks the site | PHP error from `vendor/`, only on an update PR | fix PR on the site, or hold the package |
| `renovate-config` | Renovate proposed something the site cannot install | artifact update problem, stale lock | change the preset |
| `credentials` | A secret or token is wrong or expired | 401, 403, `SignatureDoesNotMatch`, access denied | human |
| `craft-ci` | A bug in the shared action or scripts | fails the same way on unrelated PRs or sites | PR against craft-ci |
| `site` | The PR's own code is wrong | error in the site's templates, modules or config | the PR author |
| `unknown` | The agent cannot tell | | human reads the log |

Rules: `unknown` is always allowed and preferred to a guess. One run gets one class. When the same
cause fails several runs (Verify and preview on one PR), they are reported as one item.

## The Slack message

Posted to `#devops`, created 14 Dec 2026 for continuous messages on the state of the infrastructure.

Each run produces three posts, a layout settled in test runs on 14 Dec:

1. A placeholder, `Fleet CI 14 Dec`. Claude Tag posts it before the run starts, as the root of the
   thread the job runs in, so it carries the date and nothing else.
2. The report, as a second top-level message of at most 12 lines.
3. Evidence, as one reply in the placeholder's thread, only when something failed or recovered: the
   failed step, at most five log lines per item, and anything inferred marked as such.

The report opens with a status line, `All green` or `Action needed (n)`, counting only failures that
are still failing. Each of those gets a block of three lines. Up to four summary lines follow, each
left out when empty:

```
*Action needed (1)*
*nfi #252* Verify failed · renovate-config · repeats
league/csv 9.31.1 needs PHP 8.3 and the site is on 8.2, so composer.lock was not updated.
Next: restrict the preset to versions the site's PHP can install. https://github.com/Feedsystem/nfi/pull/252
Recovered: nfi #244 (transient)
Waiting for merge: nch #33 (checks passing)
Merged: nch #31 · nfi #251
Not checked: <repo or fact that could not be read>
Details in the thread under "Fleet CI 14 Dec".
```

A green night is the status line plus the summary lines, with no list of what succeeded. The report
has no timestamps, run counts or snapshot ages (a stale snapshot is a failure block), and no account
of what the agent did or did not check; uncertainty goes in the thread or becomes class `unknown`.

The report has to be enough to act on without opening a link, because haven2 sits behind Vercel
sign-in and most readers of the channel cannot open it yet.

The message contains repo names, package names and short error text. It never contains secrets, and
it names no person: no author, committer or triggering user. That matches haven2's rule on person data.

## Contract with haven2 (second phase)

haven2 pulls the run facts itself with its read-only GitHub client. The agent adds only its judgement,
through two routes guarded by a secret that is valid on these routes alone:

- `PUT /api/v1/ci/runs/<github run id>/classification` with `failure_class` (one of the seven above),
  `cause` (one line), `next_action` (one line), `excerpt` (at most 10 log lines), `repeats` (boolean).
- `PUT /api/v1/ci/digests/<date>` with `body` (the Slack message as markdown) and `counts`
  (`{"sites": n, "failed": n, "by_class": {...}}`).

Both are idempotent, so a second run of the agent on the same day replaces the first. When the view
exists, the Slack message gains one link to `/ci`.

## Open points to verify before building

1. Confirmed 14 Dec: Claude in `#devops` reads Actions runs and job logs in the three site repos, with
   the repos attached read-only. Test runs of the job on 14 Dec read all three repos; the 09:30 run on
   15 Dec is the first on the schedule itself.
2. That scheduled jobs are enabled for the organisation (Routines, under Remote sessions).
3. That the job keeps to read-only behaviour when the channel's GitHub grant allows more. The prompt
   forbids changes; a read-only grant enforces it.
4. Where the model runs, given the open question on EU routing (NLF-2899).
5. Whether haven2's production token for Feedsystem can read Actions runs (second phase). Whether the
   job can call haven2's write routes depends on the channel's domain allowlist.

## Done when

- The report has run for ten working days.
- Every failure in that period has a class, and Svale agrees with the class in at least nine of ten.
- A green night produces a report of a few lines, and a missed Snapshot is reported as a failure.

## After this

1. Retry on transient failures (NLF-2916), decided after the ten working days. Six of about 160 Verify
   attempts since 1 Oct were transient, in three incidents. Claude Tag attaches repos as read or push
   only, so the agent stays read-only; the route is a workflow in each site that re-runs a failed run
   once with the built-in token and `actions: write`.
2. The haven2 view, built in the haven2 repo against the contract above.
3. The steward (NLF-2887): for `upstream`, `renovate-config` and `craft-ci`, open a fix PR and say how
   to undo it. One attempt per failure, never on a Renovate branch (NLF-2906), never a merge.
