# MariaDB sites Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A site whose production database is MariaDB declares it in `.netlife/fleet.json`, and the snapshot and the drift check follow it, while MySQL sites behave exactly as today.

**Architecture:** `manifest.sh` resolves a new `database` block to `DATABASE_TYPE`/`DATABASE_VERSION` (default `mysql`/`8.0`). The snapshot workflow starts the scratch database with `docker run` from `<type>:<version>` instead of a `services:` block, and `snapshot.sh` runs its clients through `docker exec` in that container when `SCRATCH_CONTAINER` is set. `onboard-files.sh` compares `.ddev/config.yaml` with the resolved engine.

**Tech Stack:** bash, jq, GitHub Actions, docker; tests are the repo's bash tests (`tests/*.test.sh`, run with `bash tests/<name>.test.sh`).

**Spec:** `docs/superpowers/specs/2026-12-17-mariadb-sites-design.md`

## Global Constraints

- A manifest without `database` resolves to `mysql` / `8.0`; every existing MySQL behaviour and test stays as it is.
- `database.type` is one of `mysql`, `mariadb`; `database.version` matches `^[0-9]+\.[0-9]+$`.
- Scratch image is exactly `<type>:<version>` (`mysql:8.0`, `mariadb:11.4`).
- Clients per engine: MySQL `mysql` / `mysqldump`; MariaDB `mariadb` / `mariadb-dump` (the `mariadb:11.x` images have no `mysql*` names).
- `mariadb-dump` gets today's dump options minus `--set-gtid-purged=OFF`.
- No changes to `action.yml`, craft-preview, `onboard-secrets.sh` behaviour, or `examples/fleet.json`.
- Work on branch `mariadb-sites` from `main`. Never merge to `main`; moving the `v1` tag is the developer's step.

## Review Focus

1. A manifest with `database: {}` or only `type`: resolves the missing half to its default (`mysql` / `8.0`), not to an empty image name. Test in Task 1.
2. `type: mariadb` with no `version`: resolves to `mariadb` / `8.0`, which is a wrong image. Validation must require `version` whenever `type` is not `mysql`. Test in Task 1.
3. A DDEV version written unquoted (`version: 11.4`) or quoted (`"11.4"`) compares equal. Test in Task 4.
4. An invalid manifest in the drift check: the `ddev database` line falls back to `mysql 8.0` and the `manifest` line already reports the problem, rather than the script exiting. Test in Task 4.
5. The scratch container never becoming ready (image pull fails): the workflow step fails with a clear message instead of `snapshot.sh` failing later on a connection error. Covered by the wait loop in Task 3; checked by reading the step.

---

### Task 1: `database` block in the manifest

**Files:**
- Modify: `scripts/manifest.sh` (validation list, `unknown(...)` allowed keys, resolution, final `printf`, header comment)
- Modify: `fleet.schema.json` (new `database` property)
- Test: `tests/manifest.test.sh`

**Interfaces:**
- Produces: `manifest.sh` prints two more lines after `BRANCH_DEVELOP`: `DATABASE_TYPE=<mysql|mariadb>` and `DATABASE_VERSION=<major.minor>`.

- [ ] **Step 1: Write the failing tests** in `tests/manifest.test.sh`:
  - `assert_defaults` also asserts `DATABASE_TYPE=mysql` and `DATABASE_VERSION=8.0`.
  - `test_database_mariadb`: `{"database":{"type":"mariadb","version":"11.4"}}` → exit 0, `mariadb`, `11.4`.
  - `test_database_empty_block`: `{"database":{}}` → exit 0, `mysql`, `8.0`.
  - `test_database_mysql_version_only`: `{"database":{"version":"8.4"}}` → exit 0, `mysql`, `8.4`.
  - `test_database_mariadb_needs_version`: `{"database":{"type":"mariadb"}}` → exit 2, stderr contains `database.version is required`.
  - `test_database_bad_type`: `{"database":{"type":"postgres","version":"16"}}` → exit 2, stderr contains `database.type must be one of: mysql, mariadb`.
  - `test_database_bad_version`: `{"database":{"type":"mariadb","version":"11"}}` and `"version":11.4` (number) → exit 2, stderr contains `database.version must match`.
  - `test_database_unknown_key`: `{"database":{"engine":"mariadb"}}` → exit 2.

- [ ] **Step 2: Run** `bash tests/manifest.test.sh` → the new tests and every test using `assert_defaults` FAIL.

- [ ] **Step 3: Implement** in `scripts/manifest.sh`: add `"database"` to the top-level allowed keys, `block("database"; ["type","version"])`, the type enum, the version pattern (`^[0-9]+\.[0-9]+$`, string only), and `database.version is required when database.type is not mysql`. Resolve `type` with `// "mysql"`, `version` with `// "8.0"`, print them as above. Add the block to `fleet.schema.json` with `additionalProperties: false`, `type` enum and default `mysql`, `version` pattern and default `8.0`, and a description naming it as production's engine.

- [ ] **Step 4: Run** `bash tests/manifest.test.sh` → all pass (including the fixture-driven cases).

- [ ] **Step 5: Commit** `git add scripts/manifest.sh fleet.schema.json tests/manifest.test.sh && git commit -m "manifest: database block for the production engine"`

### Task 2: `snapshot.sh` per engine, clients in the scratch container

**Files:**
- Modify: `scripts/snapshot.sh`
- Test: `tests/snapshot-scrub.test.sh` (shim tests), Create: `tests/snapshot-engines.test.sh` (docker, end to end)

**Interfaces:**
- Consumes: env `DATABASE_TYPE` (`mysql` default, `mariadb`), env `SCRATCH_CONTAINER` (optional; empty means host clients, as today).
- Produces: the same upload as today. When `SCRATCH_CONTAINER` is set, every client call (existence query, both source dumps, all scratch `mysql` calls, final dump) runs as `docker exec -i "$SCRATCH_CONTAINER" <client> ...`.

- [ ] **Step 1: Write the failing shim tests** in `tests/snapshot-scrub.test.sh`. Add a `docker` shim that logs `DOCKER $*` and then execs the remaining args after `exec -i <name>` from `$T/bin` (so the existing `mysql`/`mysqldump` shims still record), plus `mariadb` and `mariadb-dump` shims identical to `mysql`/`mysqldump` but logging `MQUERY`/`MCALL`/`MDUMP`.
  - `test_container_clients`: `SCRATCH_CONTAINER=scr` → exit 0; every `QUERY`/`CALL`/`DUMP` line is preceded in the log by a `DOCKER exec -i scr` line; no client ran without it (count of `DOCKER exec -i scr` lines equals count of client log lines).
  - `test_mariadb_clients`: `DATABASE_TYPE=mariadb SCRATCH_CONTAINER=scr` → exit 0; log has `MDUMP` lines and no `DUMP ` lines; no `MDUMP` line contains `--set-gtid-purged`.
  - `test_bad_database_type`: `DATABASE_TYPE=postgres` → non-zero exit, nothing dumped.
  - Existing tests stay unchanged and keep passing (no `SCRATCH_CONTAINER`, default `mysql`).

- [ ] **Step 2: Run** `bash tests/snapshot-scrub.test.sh` → the three new tests FAIL.

- [ ] **Step 3: Implement** in `scripts/snapshot.sh`: validate `DATABASE_TYPE` (`mysql|mariadb`, else `echo "DATABASE_TYPE must be mysql or mariadb" >&2; exit 1` before any client call); pick `client`/`dump` names and drop `--set-gtid-purged=OFF` for MariaDB (both the source dump options and the final scratch dump); build a `run=()` prefix that is `(docker exec -i "$SCRATCH_CONTAINER")` or empty, and use `"${run[@]}"` before every client. Update the header comment (new env, "a local MySQL or MariaDB on 127.0.0.1:$SCRATCH_PORT").

- [ ] **Step 4: Run** `bash tests/snapshot-scrub.test.sh` → all pass.

- [ ] **Step 5: Write the end-to-end test** `tests/snapshot-engines.test.sh`, modelled on `tests/scrub-sql.test.sh` (SKIP and pass when docker is unavailable or an image cannot start). For each engine `mysql:8.0` and `mariadb:11.4`: create a docker network; start a source container and a scratch container on it (scratch started with `--port=3307`, as Task 3 does); seed the source database `site` with `tests/fixtures/scrub-base.sql`; put an `aws` shim on PATH that copies its source file to `$T/upload/`; run `snapshot.sh` with `DATABASE_TYPE`, `SCRATCH_CONTAINER=<scratch>`, `DB_HOST=<source container name>`, `DB_NAME=site`, `DB_USER=root`, `DB_PASSWORD=` per the image's empty-root setup, `SLUG=t`, bucket/region dummies.
  - `test_mysql_end_to_end` and `test_mariadb_end_to_end`: exit 0; `gunzip -c $T/upload/latest.sql.gz` contains `CREATE TABLE \`users\``; contains `user1@example.test`; does not contain `real@client.no`.
  - Containers and network are removed on exit (`trap`).
  - Note for the implementer: the source user is root with an empty password, so either let `snapshot.sh` accept an empty `DB_PASSWORD` for this test (do not weaken its `:?` checks for production) or create a password user in the seeded source; the second keeps `snapshot.sh` unchanged and is preferred.

- [ ] **Step 6: Run** `bash tests/snapshot-engines.test.sh` → both pass (on this machine docker is OrbStack). If the MariaDB case fails on dump or restore, that is a real finding: fix `snapshot.sh`, not the test.

- [ ] **Step 7: Commit** `git add scripts/snapshot.sh tests/snapshot-scrub.test.sh tests/snapshot-engines.test.sh && git commit -m "snapshot: dump and scrub with the site's database engine"`

### Task 3: Snapshot workflow starts the scratch database from the manifest

**Files:**
- Modify: `.github/workflows/snapshot.yml`
- Test: `tests/workflows.test.sh`

**Interfaces:**
- Consumes: `steps.manifest.outputs.DATABASE_TYPE` / `DATABASE_VERSION` (Task 1); `snapshot.sh` env `DATABASE_TYPE`, `SCRATCH_CONTAINER` (Task 2).

- [ ] **Step 1: Write the failing tests** in `tests/workflows.test.sh`: replace `test_snapshot_has_service` with
  - `test_snapshot_has_no_service`: `jobs.snapshot.services` is absent.
  - `test_snapshot_starts_scratch`: a step named `Start scratch database` exists between `Resolve manifest` and `Snapshot`; its `run` contains `--network host`, `--port=3307` and `${DATABASE_TYPE}:${DATABASE_VERSION}` (or the env names the step uses for the manifest outputs).
  - `test_snapshot_passes_engine`: the `Snapshot` step env has `DATABASE_TYPE: ${{ steps.manifest.outputs.DATABASE_TYPE }}` and `SCRATCH_CONTAINER` equal to the name the start step uses.

- [ ] **Step 2: Run** `bash tests/workflows.test.sh` → the three FAIL.

- [ ] **Step 3: Implement** in `.github/workflows/snapshot.yml`: drop `services:`; add step `Start scratch database` (`if: steps.source.outputs.run == 'true'`) that runs `docker run -d --name craft-ci-scratch --network host` with `MYSQL_ALLOW_EMPTY_PASSWORD=yes` for `mysql` or `MARIADB_ALLOW_EMPTY_ROOT_PASSWORD=1` for `mariadb`, image `<type>:<version>`, command `--port=3307`; then waits up to 3 minutes for a real `SELECT 1` over TCP on 127.0.0.1:3307 through `docker exec` (the entrypoint's temporary server answers ping too early, see `tests/scrub-sql.test.sh`), and on timeout prints `docker logs` and fails with `::error::scratch database <image> did not become ready`. Pass `DATABASE_TYPE` and `SCRATCH_CONTAINER: craft-ci-scratch` to the Snapshot step.

- [ ] **Step 4: Run** `bash tests/workflows.test.sh` → all pass. Also run `bash tests/action-yml.test.sh` → unchanged pass.

- [ ] **Step 5: Commit** `git add .github/workflows/snapshot.yml tests/workflows.test.sh && git commit -m "snapshot workflow: scratch database from the manifest's engine"`

### Task 4: Drift check follows the manifest

**Files:**
- Modify: `scripts/onboard-files.sh` (the `ddev database` block, a new `preview database` check, comment)
- Test: `tests/onboard-files.test.sh`

**Interfaces:**
- Consumes: `manifest.sh` output `DATABASE_TYPE` / `DATABASE_VERSION` (Task 1).
- Produces report lines: `ok ddev database: <type> <version>`; `todo ddev database: database is '<got>', expected type: <type> and version: "<version>" in .ddev/config.yaml (from .netlife/fleet.json)`; `todo preview database: previews run on the MySQL preview server; remove the preview block or provision a MariaDB preview server`.

- [ ] **Step 1: Write the failing tests** in `tests/onboard-files.test.sh`:
  - `test_mariadb_is_todo` stays as is (no `database` block → expects MySQL, MariaDB DDEV is `todo`).
  - `test_mariadb_manifest_matching_ddev_is_ok`: manifest with `"database":{"type":"mariadb","version":"11.4"}` and no `preview` block, DDEV `type: mariadb`, `version: "11.4"` → `ok ddev database: mariadb 11.4`, no `preview database` line.
  - `test_mariadb_manifest_unquoted_version`: same with `version: 11.4` in DDEV → `ok ddev database`.
  - `test_mariadb_manifest_mysql_ddev_is_todo`: MariaDB manifest, DDEV `mysql 8.0` → one `todo ddev database` line containing `expected type: mariadb`.
  - `test_mariadb_with_preview_block_is_todo`: MariaDB manifest with `"preview":{}`, matching DDEV → one `todo preview database` line, exit 1.
  - `test_invalid_manifest_falls_back_to_mysql`: manifest `{"database":{"type":"postgres"}}`, DDEV `mysql 8.0` → `diff manifest` line and `ok ddev database: mysql 8.0`, exit 1.
  - `test_nch_shape_is_clean` unchanged and passing.

- [ ] **Step 2: Run** `bash tests/onboard-files.test.sh` → the new tests FAIL.

- [ ] **Step 3: Implement** in `scripts/onboard-files.sh`: after the manifest section, read `DATABASE_TYPE`/`DATABASE_VERSION` from `bash "$MANIFEST_SH" "$mpath"` (with `MANIFEST_NO_REMOTE=1`), falling back to `mysql`/`8.0` when it fails or the file is missing; compare with the DDEV values (the existing awk already strips quotes); emit the lines above. Emit `todo preview database` only when the resolved type is `mariadb` and `jq -e 'has("preview")'` holds.

- [ ] **Step 4: Run** `bash tests/onboard-files.test.sh` and `bash tests/onboard.test.sh` → all pass.

- [ ] **Step 5: Commit** `git add scripts/onboard-files.sh tests/onboard-files.test.sh && git commit -m "drift check: ddev database follows the manifest; no previews on MariaDB"`

### Task 5: Docs and the onboarding skill

**Files:**
- Modify: `.claude/skills/onboard-site/SKILL.md` (stage 4 `ddev database` bullet; resume table gets `todo preview database` → stage 4)
- Modify: `.claude/skills/onboard-site/hosts.md` (Servebolt: ask which engine and version production runs; it is often MariaDB, Servebolt runs its own build of 11.4)
- Modify: `.claude/skills/onboard-site/conventions.md` (nightly snapshot: "a read-only database user", restores into a scratch database of the site's engine)
- Modify: `scripts/onboard-secrets.sh` help texts at the `SOURCE_DB_HOST`, `SOURCE_DB_USER`, `SOURCE_SSH_HOST` descriptions and the "Snapshot source" section title: "MySQL" → "the database" where it names the engine generically; leave the SQL and "MySQL allows 32 characters" as they are.
- Test: `tests/skill.test.sh`, `tests/onboard-secrets.test.sh`

- [ ] **Step 1: Edit** the files above. The SKILL.md bullet says: verify runs the site in DDEV with the engine in the manifest's `database` block (default MySQL 8.0); for a MariaDB production add `"database": {"type": "mariadb", "version": "<major.minor>"}` and keep `.ddev/config.yaml` on the same; MariaDB sites have no previews.
- [ ] **Step 2: Run** `bash tests/skill.test.sh` and `bash tests/onboard-secrets.test.sh` → pass (fix any test that pinned the old wording only if the wording change was intended).
- [ ] **Step 3: Run every suite:** `for f in tests/*.test.sh; do bash "$f" || echo "FAILED $f"; done` → no `FAILED` line.
- [ ] **Step 4: Commit** `git add .claude/skills/onboard-site scripts/onboard-secrets.sh docs/superpowers && git commit -m "docs: MariaDB sites in the onboarding skill"` (includes the spec and this plan).
