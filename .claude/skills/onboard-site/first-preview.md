# First preview

A preview is a temporary Forge site for one PR, built by `netliferesearch/craft-preview` when the PR
gets the `preview` label. It runs the PR branch on the shared preview server, seeded from the same
scrubbed snapshot verify uses, behind basic auth. Every push redeploys it; removing the label,
closing the PR, or the nightly sweep (03:00 UTC) removes the site, its database and its user. The
first one is walked through with the developer watching, because it is the first time the preview
server builds this site.

## Before labelling

Check these, and explain anything missing:

- The snapshot from stage 7 exists (`ok snapshot dump` from `scripts/onboard-status.sh`), and the
  personal-data scan was clean.
- The drift check reports `ok preview caller` (stage 4 added `.github/workflows/preview.yml` if it was
  missing, and the onboarding PR has merged).
- The secrets and variables previews use are `ok` in the `scripts/onboard-secrets.sh` dry run:
  `FORGE_API_TOKEN`, `PREVIEW_SECRET`, `PREVIEW_BASIC_AUTH_PASSWORD`, `SNAPSHOT_READ_KEY`,
  `SNAPSHOT_READ_SECRET`, `FORGE_ORG`, `FORGE_PREVIEW_SERVER_ID`.
- Forge's GitHub connection can read the repo, since the preview server pulls the PR branch. For a
  Feedsystem repo this is the Forge GitHub app's access in that organisation; ask the developer to
  confirm.
- The drift check reports `ok preview label`. On `todo preview label`, offer to create the label, and
  after a yes run
  `gh label create preview --repo <owner>/<repo> --description "Build a preview site for this PR"`.

## Choosing the PR

List the open PRs:

```bash
gh pr list --repo <owner>/<repo> --state open --json number,title,headRefName,isCrossRepository
```

PRs from forks get no preview (they have no access to the secrets). Suggest an open PR from a branch
in the repo, and let the developer choose. If there is none, offer to open a draft PR with an empty
commit on a branch `fleet-preview-check` from `main`, and close it when the check is done. Both the
push and the PR wait for a yes.

## Labelling and watching

Note the current time, then, after a yes:

```bash
gh pr edit <number> --repo <owner>/<repo> --add-label preview
```

A few seconds later, find the run the label started. Take it only if its `createdAt` is after the time
you noted and its branch is the PR's; otherwise wait and list again.

```bash
gh run list --repo <owner>/<repo> --workflow preview.yml --event pull_request --limit 3 --json databaseId,createdAt,headBranch
gh run watch <run id> --repo <owner>/<repo> --exit-status
```

When the run is green, the PR has a comment with the preview's URL, the basic auth user and the admin
login. Point the developer to the comment; do not copy the passwords from it into the conversation.
The basic auth password is the shared `PREVIEW_BASIC_AUTH_PASSWORD`, which the developer can look up
in the `Craft Fleet CI` item. A red run: read the failing step with
`gh run view <run id> --repo <owner>/<repo> --log-failed` and explain it.

## The checklist

Walk through these with the developer, one at a time:

1. The preview host (`pr-<number>-<slug>.on-forge.com`) answers over HTTPS and asks for basic auth.
2. In Forge, the preview site's web directory is `/web`, and its deployment log shows `db/restore`,
   `users/create` and `up`.
3. Every site in the install renders. The site URLs come from `preview.siteUrls` in the manifest:
   `gh api repos/<owner>/<repo>/contents/.netlife/fleet.json --jq .content | base64 -d | jq .preview`.
   Without that key, craft-preview maps each `baseUrl` variable in `config/project/sites/*.yaml` to `/`,
   so a multi-site install needs explicit paths (for example `{ "EN_URL": "/en" }`) to show more than
   one site. Open each path on the preview host. Missing paths are a small follow-up PR to the
   manifest.
4. Images render. Uploads are not supported on previews, and a site that keeps its assets in an S3
   bucket needs read-only credentials passed through the preview workflow's `extra-env` before images
   show. Broken images for that reason do not hold up the onboarding; note them as a follow-up.
5. The control panel at `/admin` logs in as `preview` with the password from the comment (the
   snapshot has every password scrubbed, so this user is created on the first deploy). The only
   expected warning is Craft's license banner, because Craft sees the `on-forge.com` host as a
   public domain.
6. A push to the PR redeploys the preview, and removing the label removes the site, its database and
   its user in Forge.

When the developer is done, offer to remove the label (after a yes:
`gh pr edit <number> --repo <owner>/<repo> --remove-label preview`), and to close the draft PR if
one was opened for the check. Then ask the developer to confirm that the first preview worked; nothing
else records it.
