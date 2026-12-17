# MariaDB sites in the fleet

## Intent

Let a site whose production database is MariaDB join the fleet with the same engine end to end:
production, the nightly snapshot, verify and local DDEV. The first such site is
`netliferesearch/ungytring` (Servebolt, MariaDB 11.4 in DDEV). Its onboarding is paused at stage 3
until this lands.

Today the fleet assumes MySQL 8.0 throughout: `snapshot.sh` dumps with the runner's MySQL client and
restores into a `mysql:8.0` service, and the drift check requires `mysql 8.0` in `.ddev/config.yaml`
(phase 2 spec, decision 6). A MariaDB 11.x dump can fail on both the dump (MySQL-only options) and the
restore (`uca1400` collations MySQL 8.0 does not know).

## Goals

- The site states its production engine once, in `.netlife/fleet.json`.
- The snapshot dumps with the client that matches that engine and restores into a scratch database of
  the same engine and version.
- verify runs on that engine, through the site's own DDEV config (no change to `action.yml`).
- The drift check requires `.ddev/config.yaml` to match the manifest, so local dev and verify cannot
  drift from production without notice.

## Non-goals

- Previews for MariaDB sites. The Forge preview server runs MySQL. A second, MariaDB preview server
  is possible later (Forge provisions MariaDB 10.11 and 11.4, and craft-preview picks the server per
  repo through `FORGE_PREVIEW_SERVER_ID`), but not now.
- Converting dumps from one engine to another.
- PostgreSQL.

## Anti-goals

- Any change in behaviour for existing MySQL sites. A manifest without the new field resolves to
  MySQL 8.0, exactly as today.

## Approaches

Where the engine is declared:

- **A1, manifest field (chosen).** `database: { type, version }` in `.netlife/fleet.json`, resolved
  by `manifest.sh`. The snapshot is about production, and the manifest is where fleet settings live.
  The drift check can compare DDEV against it.
- A2, read `.ddev/config.yaml`. Nothing new to configure, but a local DDEV change would silently
  change how production is dumped, and the drift check would have nothing to compare with.

How the snapshot job gets a scratch database of the right engine:

- **B1, `docker run` in a step (chosen).** The image follows the manifest; one job.
- B2, two jobs, the second using `services:` with the image from the first job's output. Tidier
  YAML, slower and more moving parts. (`services:` cannot read step outputs, so one job with
  `services:` is not possible.)

## Design

1. **Manifest.** New optional block `"database": { "type": "mysql" | "mariadb", "version": "<major.minor>" }`.
   Defaults: `mysql`, `8.0`. `manifest.sh` validates it (known keys, type enum, version matching
   `^[0-9]+\.[0-9]+$`) and prints `DATABASE_TYPE` and `DATABASE_VERSION`. `fleet.schema.json` gains the
   same block. `examples/fleet.json` stays as is (MySQL default).
2. **Snapshot workflow.** The `services: mysql` block goes. A step after "Resolve manifest" starts the
   scratch database with `docker run` from image `<type>:<version>`, on the host network, listening on
   port 3307, with an empty root password, and waits until it answers. The Snapshot step passes
   `DATABASE_TYPE` to `snapshot.sh`.
3. **snapshot.sh.** Every client call (the table check against the source, the dump, restore, scrub
   and the final dump) runs through `docker exec -i <scratch container>`, so the client always matches
   the engine; the container is on the host network, so it reaches the SSH tunnel on 127.0.0.1. Dump
   command and options per engine: `mysqldump` with today's options for MySQL; `mariadb-dump` without
   `--set-gtid-purged` for MariaDB. My call: the MySQL path also moves to the container client, so
   both engines take the same path; the client is the same major version as before.
4. **Drift check (`onboard-files.sh`).** The `ddev database` line compares `.ddev/config.yaml` with the
   manifest's resolved engine and version instead of the fixed `mysql 8.0`, and its `todo` text names
   the expected values. New line: a manifest with `database.type` `mariadb` and a `preview` block gives
   `todo preview database: previews run on the MySQL preview server; remove the preview block or
   provision a MariaDB preview server`.
5. **Docs.** The onboard-site skill: in `hosts.md` (Servebolt), ask which engine and version production
   runs; in `SKILL.md` stage 4, the `ddev database` bullet explains the `database` block and that
   `.ddev/config.yaml` follows it. Wording that says "MySQL" where it means "the database" in
   `onboard-secrets.sh` help texts becomes engine-neutral where it is cheap.
6. **Tests.** `manifest.test.sh`: defaults, a valid MariaDB block, each invalid case.
   `onboard-files.test.sh`: MariaDB manifest with matching DDEV is `ok`, mismatch is `todo`, MariaDB with
   a preview block gives the new `todo`, no `database` block keeps today's behaviour.

## Known risk

Servebolt runs its own customised build of MariaDB 11.4. The scratch database is upstream
`mariadb:11.4`, the same major.minor, so dump format and collations match. If the custom build adds
something upstream lacks (a storage engine, a plugin, a default `sql_mode`), the first snapshot's
restore fails with that error in the log; it is handled then, per site, not designed for up front.

## Left to the builder

- How the scratch-database wait loop is written, and the container name.
- How `snapshot.sh` is exercised locally before release (for example against throwaway `mysql:8.0` and
  `mariadb:11.4` containers with a small seeded database, with the upload stubbed).

## Release

Site callers use craft-ci at `ref: v1`. The change reaches sites only when `v1` moves after the merge
to `main`, which the developer does. ungytring's onboarding resumes at stage 4 after that, with
`"database": { "type": "mariadb", "version": "<production's version>" }` in its manifest.
