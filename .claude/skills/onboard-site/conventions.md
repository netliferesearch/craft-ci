# Fleet conventions

Explain each of these when the stage that needs it comes up, in about the words used here.

## Update PRs target `main`

Renovate opens its update PRs against `main`, the branch production deploys from, so an update that
merges goes out with the next deploy. Sites with a `develop` branch get the change through the
back-merge (below).

## `baseBranchPatterns` on a site whose default branch is `develop`

Renovate reads its config from the default branch and, without being told otherwise, targets it. A
site whose default branch is `develop` therefore needs `"baseBranchPatterns": ["main"]` in
`renovate.json`. Add it to Renovate's "Configure Renovate" PR before merging that PR.

## Never press "Update branch" on a Renovate PR

GitHub's "Update branch" button adds a merge commit by a person, and Renovate then stops maintaining
the branch: no more rebases, no new versions. To bring a Renovate PR up to date, tick the rebase box
in the PR description, or wait for the next Renovate run.

## `verify / verify` is the required check

Branch protection on `main` requires `verify / verify`. It boots the site in DDEV on a scrubbed copy of
production, runs migrations and project config the way a deploy would, and crawls the site's pages.
Update PRs automerge only when it is green, and a red verify blocks every merge to `main`.

## The nightly snapshot

Each night the snapshot workflow opens an SSH tunnel to the production server, dumps the database
with a read-only database user (it can only `SELECT`, so the job cannot change production), restores the
dump into a throwaway database of the same engine (MySQL 8.0, or what the manifest's `database` block
names, such as MariaDB 11.4), scrubs it with `scripts/scrub.sql` and then the site's
`.netlife/scrub.sql`, and uploads it to the snapshot bucket. Craft Cloud sites connect to the database
directly instead of through a tunnel. verify and previews start from that upload.

## Why the scrub is reviewed before the first snapshot

The uploaded snapshot ends up on CI runners and preview servers. The shared scrub covers what every
Craft site has (users, sessions, tokens); only the site's own `.netlife/scrub.sql` knows about its
forms, orders and registrations. A snapshot taken before that file is right carries personal data out
of production.

## PHP in `composer.json` `require`

`composer.json` must name PHP in `require`, matching `config.platform.php` (platform `8.2` goes with
`"php": "^8.2"`). Renovate reads the site's PHP version only from `require`, and without it proposes
releases the site's PHP cannot install.

## Pin Craft with three-part versions

Craft hotfix releases have four-part versions (`5.12.0.1`). Renovate cannot parse a four-part
constraint in `composer.json`, so a site on a hotfix release names the three-part version
(`5.12.0`) in `require`.

## Back-merge from `main` to `develop`

On sites with a `develop` branch, the back-merge workflow merges `main` into `develop` after every push
to `main`, so updates merged on `main` reach `develop` without anyone doing it. On a conflict it opens
a "Back-merge main" PR for a person to resolve.
