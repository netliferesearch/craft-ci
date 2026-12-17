# Hosts

Where the developer finds the facts for `scripts/onboard-secrets.sh`, what they do on the production
host, and where to check that production deploys from `main`. The developer does every step on the
host; Claude only explains them. None of the facts asked for here is a secret, except the two Craft
Cloud values that travel as 1Password references.

## Forge

Facts for stage 5:

- `--ssh-host`: the server's public IP address, on the server's page in Forge.
- `--ssh-user`: `forge`, unless the site runs with site isolation, in which case the site's own user
  (shown on the site's page). An isolated user is the better choice, because the snapshot's login then
  cannot read the other sites on the server.
- `--db-name`: the production database, listed under the server's Database tab, or the
  `DB_DATABASE` line in the site's environment (only that line is needed).
- `--db-host`: leave out when MySQL runs on the same server (the default `127.0.0.1`). If the site uses
  a separate database server, give its address as seen from the web server.
- `--db-user`: leave out to get `snapshot_<repo name>`, so sites on one database server never share a
  user.

The server-setup file then lists two steps. The developer opens it themselves and copies the values
from it:

1. Database user: in Forge, open the server, Database, add a database user. Use the name and password
   from the file (paste the password; Forge's "Generate password" would not match the GitHub secret),
   tick only the production database, and turn read-only access on.
2. SSH key: open the server, SSH Keys, add the public key from the file, and choose the user given
   as `--ssh-user` if Forge asks.

If the server's firewall limits SSH to known addresses, the snapshot (which runs on GitHub's
runners) cannot connect. Raise that before the first snapshot run.

## Servebolt

This path is untested until the first Servebolt site is onboarded (ClickUp NLF-2893). Say so, and ask
the developer to write down every place where Servebolt differs from what follows, so it can be
corrected here.

Database engine, for stage 4: Servebolt often runs MariaDB (its own build of 11.4) rather than MySQL.
Ask which engine and version production runs; for MariaDB the manifest gets a `database` block and the
site has no previews (see the `ddev database` bullet in stage 4 of SKILL.md).

Facts for stage 5, from the Servebolt admin panel for the production environment:

- `--ssh-host`: the environment's SSH host name, in its SSH/SFTP settings.
- `--ssh-user`: the environment's Linux user, shown in the same place. There is no default, because
  Servebolt users are per site.
- `--db-name` and `--db-host`: from the environment's database settings. Servebolt's database may not
  listen on `127.0.0.1`, so pass the host the panel shows.
- `--db-user`: leave out for `snapshot_<repo name>` unless Servebolt requires another form.

The server-setup file gives the SQL to create the read-only user and the public key. On Servebolt:

1. Database user: create it with the SQL from the file as a MySQL admin, or through the panel if
   Servebolt manages database users there. The password must be the one in the file. If the panel
   only accepts a password it generates, stop: the GitHub secret would not match, and the script
   needs a change first.
2. SSH key: add the public key for the environment's user in the panel's SSH key settings, or append it
   to that user's `~/.ssh/authorized_keys`.

## Craft Cloud

Craft Cloud sites have no SSH tunnel and no server-setup file. The snapshot connects to the Cloud
database directly, and verify needs four `CRAFT_CLOUD_*` values to boot the site the way Cloud does.
All values come from the Craft Cloud console (console.craftcloud.io), production environment.

Facts for stage 5:

- `--cloud-project-id`: the project's UUID. It is also the name of the project's asset bucket.
- `--cloud-environment-id`: the UUID of the production environment. Each environment has its own.
  Both UUIDs show in the console when the project and the environment are open.
- `--cloud-asset-cdn true|false`: whether production serves assets through Cloud's asset CDN. Use
  the value production has; `true` when the site has not turned the CDN off.
- `--signing-key-ref op://...`: a reference to the production environment's signing key in the
  client's 1Password vault. If it is not stored there yet, the developer adds it first.
- `--db-host`, `--db-name`, `--db-user`: in the console under the project, Access, Database (the
  database host name, database name and user name).
- `--db-password-ref op://...`: a reference to the database password from the same page, stored in the
  client's vault by the developer.

`scripts/onboard-secrets.sh` stores the database values as `DB_*` when the repo has
`.github/workflows/backup-database.yml`, and as `SOURCE_DB_*` otherwise. It says which in its
`note database names` line.

### The off-site backup template

`netliferesearch/craft-cloud-remote-backups` is a template for daily off-site database backups of a
Cloud site, separate from the fleet. A site that has it already stores the Cloud database credentials
as `DB_*`, and the fleet's snapshot caller reuses them. The fleet does not need the template, but
decide before stage 4 applies: `scripts/onboard.sh` picks the snapshot caller by whether
`.github/workflows/backup-database.yml` exists, and stage 5 then stores the database values as `DB_*`
(with `--ref netlife/fleet-onboarding`, so the secrets script looks at the branch that has the
template). If the developer wants it added now, put the files on the onboarding branch in the site
clone. First check that none of these files exist in the site yet, and ask before replacing one that
does. Then run this as one command, with the clone's literal path in place of `<site-clone>`:

```bash
TPL=netliferesearch/craft-cloud-remote-backups; DEST=<site-clone>
mkdir -p "$DEST/scripts" "$DEST/.github/workflows"
for f in backup.sh cleanup.sh backup-assets.sh; do
  gh api "repos/$TPL/contents/scripts/$f" --jq .content | base64 -d > "$DEST/scripts/$f"
  chmod +x "$DEST/scripts/$f"
done
gh api "repos/$TPL/contents/.github/workflows/backup-database.yml" --jq .content | base64 -d > "$DEST/.github/workflows/backup-database.yml"
gh api "repos/$TPL/contents/.env.assets.example" --jq .content | base64 -d > "$DEST/.env.assets.example"
```

After it:

- Replace the placeholder `my-project` with the backup slug (for example `<slug>-prod`) in
  `backup-database.yml` and `.env.assets.example`.
- Add `.env.assets` to `.gitignore`.
- Commit them in the site clone. They go out with the onboarding PR.

The template's own settings are not fleet secrets and are not in the `Craft Fleet CI` item: the
secrets `DO_SPACES_KEY` and `DO_SPACES_SECRET` and the variables `DO_SPACES_BUCKET` and
`DO_SPACES_REGION` point at the client's backup bucket in DigitalOcean Spaces. The developer sets
them for the client. After the merge, run "Daily Database Backup" once from the Actions tab and check
that a `.sql.gz` file appears under `<slug>/db/` in that bucket.

## Deploys from main

Update PRs merge into `main`, so production has to deploy from `main`. Where the developer checks:

- Forge: the production site's page shows the deployment branch next to the repository. With Quick
  Deploy on, a push to that branch deploys.
- Servebolt: there is no built-in deploy from Git, so look at what deploys the site, usually a
  workflow in the repo's `.github/workflows` (check its `on: push: branches`) or the team's deploy
  tool.
- Craft Cloud: the production environment's branch setting in the console. Cloud deploys the
  environment when that branch is pushed.

For any host, a deploy workflow in the repo that triggers on `develop` for production means updates
merged to `main` never reach production. That needs fixing before the onboarding counts as done.

The deploy should also run `php craft up` (on Forge, in the deploy script; on Servebolt, in whatever
deploys the site) in place of separate `migrate/all` and `project-config/apply` lines. verify runs
`craft up`, which applies project config before the site's content migrations, and Craft Cloud does
the same. A deploy that migrates first can fail on a migration verify passed. Ask the developer to
check the script and change it if needed; the change is theirs to make.
