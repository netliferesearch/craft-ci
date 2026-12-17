#!/usr/bin/env bash
# Set the repo secrets and variables a fleet site needs, with as little typing as possible.
# Usage: onboard-secrets.sh <owner>/<repo> [--host forge|servebolt|cloud] [--like <owner>/<repo>]
#   [--db-host H] [--db-name N] [--db-user U] [--ssh-host H] [--ssh-user U]
#   [--cloud-project-id ID] [--cloud-environment-id ID] [--cloud-asset-cdn true|false]
#   [--signing-key-ref op://...] [--db-password-ref op://...] [--ref BRANCH] [--apply]
# Without --apply it only lists what is set and what --apply would do. With --apply it handles
# the missing names only; a secret that is already set is never read or replaced.
#
# Three kinds of values:
#   shared     the same in every fleet repo (Forge token, bucket keys, preview basic auth, and the
#              Renovate push token when no GitHub App supplies one). Read from the shared 1Password
#              item, one field per secret name (default op://tek_admin/Craft Fleet CI in the account
#              netlife.1password.com; override with FLEET_OP_ITEM and FLEET_OP_ACCOUNT). When the item
#              cannot be read and stdin is a terminal, asked for with hidden input (an answer starting
#              with op:// is read from 1Password as a secret reference); without a terminal the secret
#              is reported as todo and nothing waits. A name the GitHub
#              organisation already provides is never set on the repo.
#   generated  made here and stored nowhere else: PREVIEW_SECRET, the snapshot database password and
#              the snapshot SSH key. Losing them costs nothing, a new run makes new ones.
#   asked      plain facts about the production server: SSH host and user, database host, name and
#              user. Give them as flags; a missing one is asked for only when stdin is a terminal.
#              Without a terminal the default is used (127.0.0.1, snapshot_<repo>, and forge on Forge
#              hosts), and a fact with no default leaves its secrets as todo.
# Variables (FORGE_ORG, FORGE_PREVIEW_SERVER_ID) are copied from the --like repo, else read from the
# item, unless the organisation provides them. No secret value is ever printed.
#
# The generated database password and SSH public key have to be installed on the production server.
# --apply writes those two steps to a file readable only by you and prints its path, so the password
# never appears in the terminal. The file holds that password, so a person has to open it.
# Craft Cloud sites (--host cloud): the shared secrets plus CRAFT_CLOUD_PROJECT_ID, _ENVIRONMENT_ID,
# _USE_ASSET_CDN and _SIGNING_KEY, and the database (DB_* when the repo has the backup workflow
# .github/workflows/backup-database.yml, SOURCE_DB_* otherwise). Those are plain facts from the Cloud
# console (production environment), given with the flags above and --db-host/--db-name/--db-user;
# nothing is generated and no SSH secrets or server-setup file exist. The signing key and the
# database password are read from 1Password references (--signing-key-ref, --db-password-ref).
# --ref BRANCH looks for the backup workflow on that branch (the onboarding branch, before it merges).
# Exit 0: nothing missing. Exit 1: something is still missing. Exit 2: usage error.
set -euo pipefail

# shellcheck source=fleet-lib.sh
. "$(dirname "$0")/fleet-lib.sh"

SHARED="FORGE_API_TOKEN PREVIEW_BASIC_AUTH_PASSWORD SNAPSHOT_READ_KEY SNAPSHOT_READ_SECRET SNAPSHOT_WRITE_KEY SNAPSHOT_WRITE_SECRET"
VARIABLES="FORGE_ORG FORGE_PREVIEW_SERVER_ID"
DB_SECRETS="SOURCE_DB_HOST SOURCE_DB_NAME SOURCE_DB_USER SOURCE_DB_PASSWORD"
SSH_SECRETS="SOURCE_SSH_HOST SOURCE_SSH_USER SOURCE_SSH_KEY"

usage() { echo "usage: onboard-secrets.sh <owner>/<repo> [--host forge|servebolt|cloud] [--like <owner>/<repo>] [--db-host H] [--db-name N] [--db-user U] [--ssh-host H] [--ssh-user U] [--cloud-project-id ID] [--cloud-environment-id ID] [--cloud-asset-cdn true|false] [--signing-key-ref op://...] [--db-password-ref op://...] [--ref BRANCH] [--apply]" >&2; exit 2; }

repo="" host=forge like="" apply=0
db_host="" db_name="" db_user="" ssh_host="" ssh_user=""
cloud_project="" cloud_env="" cloud_cdn="" signing_ref="" db_password_ref="" ref=""
while [ $# -gt 0 ]; do
  case "$1" in
    --host) [ $# -ge 2 ] || usage; host="$2"; shift 2 ;;
    --like) [ $# -ge 2 ] || usage; like="$2"; shift 2 ;;
    --db-host) [ $# -ge 2 ] || usage; db_host="$2"; shift 2 ;;
    --db-name) [ $# -ge 2 ] || usage; db_name="$2"; shift 2 ;;
    --db-user) [ $# -ge 2 ] || usage; db_user="$2"; shift 2 ;;
    --ssh-host) [ $# -ge 2 ] || usage; ssh_host="$2"; shift 2 ;;
    --ssh-user) [ $# -ge 2 ] || usage; ssh_user="$2"; shift 2 ;;
    --cloud-project-id) [ $# -ge 2 ] || usage; cloud_project="$2"; shift 2 ;;
    --cloud-environment-id) [ $# -ge 2 ] || usage; cloud_env="$2"; shift 2 ;;
    --cloud-asset-cdn) [ $# -ge 2 ] || usage; [[ "$2" =~ ^(true|false)$ ]] || usage; cloud_cdn="$2"; shift 2 ;;
    --signing-key-ref) [ $# -ge 2 ] || usage; [[ "$2" == op://* ]] || usage; signing_ref="$2"; shift 2 ;;
    --db-password-ref) [ $# -ge 2 ] || usage; [[ "$2" == op://* ]] || usage; db_password_ref="$2"; shift 2 ;;
    --ref) [ $# -ge 2 ] || usage; [[ "$2" =~ ^[A-Za-z0-9._/-]+$ ]] || usage; ref="$2"; shift 2 ;;
    --apply) apply=1; shift ;;
    -*) usage ;;
    *) [ -z "$repo" ] || usage; repo="$1"; shift ;;
  esac
done
[[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || usage
[[ "$host" =~ ^(forge|servebolt|cloud)$ ]] || usage
[ -z "$like" ] || [[ "$like" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || usage

status=0
say() { # state check detail
  echo "$1 $2: $3"
  case "$1" in todo) status=1 ;; esac
}

# What each name is used for, shown under its line and before its prompt.
what() {
  case "$1" in
    FORGE_API_TOKEN) echo "Forge API token. craft-preview creates, deploys and removes preview sites and their databases with it." ;;
    PREVIEW_BASIC_AUTH_PASSWORD) echo "The password people type to open a preview site. Shared, so the team has one to remember." ;;
    SNAPSHOT_READ_KEY) echo "Read-only access key (id) for the snapshot bucket. Verify and previews download the scrubbed database with it." ;;
    SNAPSHOT_READ_SECRET) echo "The secret half of the read-only bucket key." ;;
    SNAPSHOT_WRITE_KEY) echo "Read/write access key (id) for the snapshot bucket. Only the nightly snapshot job uses it, to upload the scrubbed dump." ;;
    SNAPSHOT_WRITE_SECRET) echo "The secret half of the read/write bucket key." ;;
    PREVIEW_SECRET) echo "Seed that each preview's database password, security key and admin password are derived from. Unique per repo, stored nowhere else." ;;
    FORGE_ORG) echo "Slug of the Forge organization that owns the preview server." ;;
    FORGE_PREVIEW_SERVER_ID) echo "ID of the Forge server that previews are built on." ;;
    SOURCE_DB_HOST) echo "Where the database server listens, seen from the production server. 127.0.0.1 when the database is on that server." ;;
    SOURCE_DB_NAME) echo "The production database that the nightly snapshot dumps." ;;
    SOURCE_DB_USER) echo "Read-only database user the dump logs in as. One per site, since sites often share a database server." ;;
    RENOVATE_PUSH_TOKEN) echo "Token the Renovate runner pushes branches with on this repo. Only needed when the Renovate GitHub App is not installed for the repo." ;;
    SOURCE_DB_PASSWORD) echo "Password of that read-only user. Generated here; you give the same one to the server." ;;
    SOURCE_SSH_HOST) echo "Address of the production server. The snapshot job opens an SSH tunnel to it to reach the database." ;;
    SOURCE_SSH_USER) echo "Server login for the tunnel. It needs no sudo and no database rights, so an isolated site user is the best choice." ;;
    SOURCE_SSH_KEY) echo "Private key for that login. Generated here; the public half goes on the server." ;;
  esac
}
explain() { echo "       $(what "$1")"; }
section() { echo; echo "$1"; }

have_secrets=" $(gh secret list --repo "$repo" --json name --jq '[.[].name] | join(" ")') "
have_vars=" $(gh variable list --repo "$repo" --json name --jq '[.[].name] | join(" ")') "
has() { [[ "$1" == *" $2 "* ]]; }
fleet_org_load "$repo"

# "repo", "org" or "" for a secret or variable name (the rule fleet_app_visible needs).
where() { # kind name
  local have; if [ "$1" = secret ]; then have="$have_secrets"; else have="$have_vars"; fi
  if has "$have" "$2"; then echo repo; elif fleet_org_has "$1" "$2"; then echo org; fi
}

# Read a field of the shared item. The item is probed once, on first use; when it cannot be opened
# say so once and read nothing from it. A single missing field only leaves that field empty.
ITEM_VALUE="" item_state=unknown
item_get() { # NAME  → ITEM_VALUE (not stdout: state has to survive)
  ITEM_VALUE=""
  if [ "$item_state" = unknown ]; then
    if fleet_item_readable; then item_state=ok
    else
      item_state=dead
      say note 1password "cannot read $FLEET_OP_ITEM in $FLEET_OP_ACCOUNT; sign in with op; a terminal run asks for the values, otherwise they stay todo"
    fi
  fi
  [ "$item_state" = ok ] || return 0
  ITEM_VALUE="$(op_get "$1")"
}

set_secret() { # name value
  printf '%s' "$2" | gh secret set "$1" --repo "$repo"
  say ok "secret $1" "set"
}

# Prompts are for terminals only. A flag value is used as given; otherwise ask when stdin is a
# terminal; without a terminal the default (possibly empty) applies and nothing waits.
ask() { # prompt default flagvalue  → answer on stdout
  local answer=""
  if [ -n "${3:-}" ]; then printf '%s' "$3"; return; fi
  if [ -t 0 ]; then
    printf '%s%s: ' "$1" "${2:+ [$2]}" >&2
    IFS= read -r answer || answer=""
  fi
  printf '%s' "${answer:-$2}"
}

ask_hidden() { # prompt  → answer on stdout, empty without a terminal
  local answer=""
  if [ -t 0 ]; then
    printf '%s (hidden, empty to skip): ' "$1" >&2
    IFS= read -rs answer || answer=""; echo >&2
  fi
  printf '%s' "$answer"
}

# Shared secrets
shared_secret() { # NAME
  local name="$1" value=""
  if has "$have_secrets" "$name"; then say ok "secret $name" "already set"; [ "$apply" = 1 ] || explain "$name"; return; fi
  if fleet_org_has secret "$name"; then say ok "secret $name" "organisation"; return; fi
  if [ "$apply" = 0 ]; then say todo "secret $name" "shared, read from 1Password by --apply"; explain "$name"; return; fi
  explain "$name"
  item_get "$name"; value="$ITEM_VALUE"
  [ -n "$value" ] || value="$(ask_hidden "$name")"
  # An answer that is a 1Password secret reference is resolved, never stored as text.
  if [[ "$value" == op://* ]]; then
    value="$(op read --account "$FLEET_OP_ACCOUNT" "$value" 2>/dev/null || true)"
    if [ -z "$value" ]; then say todo "secret $name" "skipped, 1Password could not read that reference"; return; fi
  fi
  if [ -n "$value" ]; then set_secret "$name" "$value"; else say todo "secret $name" "skipped, no value given"; fi
}

# A push token for Renovate expires; the item records when, as YYYY-MM-DD.
check_token_expiry() {
  local exp today soon
  item_get RENOVATE_PUSH_TOKEN_EXPIRES; exp="$ITEM_VALUE"
  [ -n "$exp" ] || return 0
  if ! [[ "$exp" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then say note "renovate token" "RENOVATE_PUSH_TOKEN_EXPIRES is not a YYYY-MM-DD date"; return; fi
  today="$(date -u +%F)"
  soon="$(date -u -v+30d +%F 2>/dev/null || date -u -d '+30 days' +%F)"
  if [[ "$exp" < "$today" ]]; then say todo "renovate token" "expired $exp; make a new one and update the item"
  elif [[ "$exp" < "$soon" || "$exp" == "$soon" ]]; then say todo "renovate token" "expires $exp; make a new one and update the item"
  else say note "renovate token" "expires $exp"; fi
}

section "Shared across the fleet: the same values as in every other fleet repo, read from the 1Password item $FLEET_OP_ITEM. If it cannot be read, a terminal run asks for a value or a 1Password reference (op://...)."
for name in $SHARED; do shared_secret "$name"; done
if fleet_app_visible; then
  say ok "secret RENOVATE_PUSH_TOKEN" "not needed, GitHub App"
else
  shared_secret RENOVATE_PUSH_TOKEN
  check_token_expiry
fi

# PREVIEW_SECRET: per-preview passwords are derived from it and the site name, so each repo can have its own.
section "Previews"
if has "$have_secrets" PREVIEW_SECRET; then say ok "secret PREVIEW_SECRET" "already set"
elif [ "$apply" = 0 ]; then say todo "secret PREVIEW_SECRET" "generated by --apply"
else set_secret PREVIEW_SECRET "$(openssl rand -hex 32)"; fi
explain PREVIEW_SECRET

# Variables: from the reference repo, else from the item
for name in $VARIABLES; do
  if has "$have_vars" "$name"; then say ok "variable $name" "already set"
  elif fleet_org_has variable "$name"; then say ok "variable $name" "organisation"
  else
    value=""; from=""
    if [ -n "$like" ]; then value="$(gh variable get "$name" --repo "$like" 2>/dev/null || true)"; from="$like"; fi
    if [ -z "$value" ] && [ "$apply" = 1 ]; then item_get "$name"; value="$ITEM_VALUE"; from="1Password"; fi
    if [ "$apply" = 0 ]; then
      if [ -n "$value" ]; then say todo "variable $name" "copied from $from by --apply"
      else say todo "variable $name" "read from 1Password by --apply${like:+, or copied from $like}"; fi
    elif [ -z "$value" ]; then say todo "variable $name" "no value in ${like:+$like or }1Password"
    else gh variable set "$name" --repo "$repo" --body "$value"; say ok "variable $name" "copied from $from"; fi
  fi
  explain "$name"
done

if [ "$host" = cloud ]; then
  section "Craft Cloud: values from the Cloud console, production environment. The signing key and database password are read from 1Password references."
  where_cloud="from the Craft Cloud console, production environment"
  # Read a 1Password reference; empty when it cannot be read.
  read_ref() { op read --account "$FLEET_OP_ACCOUNT" "$1" 2>/dev/null || true; }
  cloud_secret() { # NAME VALUE  (empty VALUE: todo)
    if [ -n "$2" ]; then set_secret "$1" "$2"; else say todo "secret $1" "skipped, no value given ($where_cloud)"; fi
  }
  # NAME VALUE-FLAG PROMPT: a flag value, else asked in a terminal.
  cloud_plain() {
    local name="$1"
    if has "$have_secrets" "$name"; then say ok "secret $name" "already set"; return; fi
    if [ "$apply" = 0 ]; then
      if [ -n "$2" ]; then say todo "secret $name" "given, set by --apply"
      else say todo "secret $name" "$where_cloud; give it as a flag to --apply"; fi
      return
    fi
    cloud_secret "$name" "$(ask "$3" "" "$2")"
  }
  # NAME REF PROMPT: a 1Password reference, else asked (hidden) in a terminal.
  cloud_ref() {
    local name="$1" value=""
    if has "$have_secrets" "$name"; then say ok "secret $name" "already set"; return; fi
    if [ "$apply" = 0 ]; then
      if [ -n "$2" ]; then say todo "secret $name" "given, set by --apply"
      else say todo "secret $name" "$where_cloud; give a 1Password reference as a flag to --apply"; fi
      return
    fi
    if [ -n "$2" ]; then
      value="$(read_ref "$2")"
      if [ -z "$value" ]; then say todo "secret $name" "skipped, 1Password could not read that reference"; return; fi
    else
      value="$(ask_hidden "$3")"
      if [[ "$value" == op://* ]]; then
        value="$(read_ref "$value")"
        if [ -z "$value" ]; then say todo "secret $name" "skipped, 1Password could not read that reference"; return; fi
      fi
    fi
    cloud_secret "$name" "$value"
  }
  cloud_plain CRAFT_CLOUD_PROJECT_ID "$cloud_project" "Craft Cloud project ID"
  cloud_plain CRAFT_CLOUD_ENVIRONMENT_ID "$cloud_env" "Craft Cloud production environment ID"
  cloud_plain CRAFT_CLOUD_USE_ASSET_CDN "$cloud_cdn" "Use the asset CDN (true or false)"
  cloud_ref CRAFT_CLOUD_SIGNING_KEY "$signing_ref" "Craft Cloud signing key"

  # The backup template keeps the database in DB_*; a site without it uses SOURCE_DB_*.
  section "Database (direct connection to the Cloud database with read-only credentials)"
  backup_state=none
  if berr="$(gh api "repos/$repo/contents/.github/workflows/backup-database.yml${ref:+?ref=$ref}" 2>&1 >/dev/null)"; then backup_state=yes
  elif [[ "$berr" == *404* ]]; then backup_state=no
  else say todo "database" "could not tell whether the repo has the backup workflow ($berr); rerun, or set the database secrets by hand"; fi
  if [ "$backup_state" != none ]; then
    if [ "$backup_state" = yes ]; then prefix=DB_; else prefix=SOURCE_DB_; fi
    say note "database names" "$([ "$backup_state" = yes ] && echo "backup workflow found, using DB_*" || echo "no backup workflow, using SOURCE_DB_*")"
    cloud_plain "${prefix}HOST" "$db_host" "Database host (from the Cloud console)"
    cloud_plain "${prefix}NAME" "$db_name" "Database name"
    cloud_plain "${prefix}USER" "$db_user" "Read-only database user"
    cloud_ref "${prefix}PASSWORD" "$db_password_ref" "Database password"
  fi
  exit "$status"
fi

# Snapshot source: database user and SSH tunnel on the production server
section "Snapshot source: how the nightly job reads the production database (an SSH tunnel to the server, then a read-only database user)"
missing_db="" missing_ssh=""
for name in $DB_SECRETS $SSH_SECRETS; do
  if has "$have_secrets" "$name"; then say ok "secret $name" "already set"
  else
    case "$name" in SOURCE_DB_*) missing_db="$missing_db $name" ;; *) missing_ssh="$missing_ssh $name" ;; esac
    if [ "$apply" = 0 ]; then
      case "$name" in
        SOURCE_DB_PASSWORD|SOURCE_SSH_KEY) say todo "secret $name" "generated by --apply" ;;
        *) say todo "secret $name" "asked for by --apply" ;;
      esac
    fi
  fi
  [ "$apply" = 1 ] || explain "$name"
done
if [ "$apply" = 0 ]; then
  [ -z "$missing_db$missing_ssh" ] || say note "server setup" "--apply also writes the steps for the production server (database user, SSH key) to a private file"
  exit "$status"
fi

steps="" steps_written=0
if [ -n "$missing_db$missing_ssh" ]; then
  steps="$(mktemp -d)/server-setup.txt"
  ( umask 077; echo "Server setup for $repo. Delete this file when both steps are done." > "$steps" )
fi

if [ -n "$missing_db" ]; then
  echo; echo "Database: host, name and user (flags, or asked in a terminal), then a password is generated."
  explain SOURCE_DB_HOST
  db_host="$(ask "Database host as seen from the server" 127.0.0.1 "$db_host")"
  explain SOURCE_DB_NAME
  db_name="$(ask "Production database name" "" "$db_name")"
  explain SOURCE_DB_USER
  # One user per site: sites that share a database server must not share a user name. MySQL allows 32 characters.
  default_user="$(printf 'snapshot_%s' "${repo#*/}" | tr 'A-Z' 'a-z' | tr -c 'a-z0-9' '_' | cut -c1-32)"
  db_user="$(ask "Read-only database user to create" "$default_user" "$db_user")"
  if [ -z "$db_name" ]; then
    for name in $missing_db; do say todo "secret $name" "skipped, no database name given"; done
  else
    db_password="$(openssl rand -hex 24)"
    set_secret SOURCE_DB_HOST "$db_host"
    set_secret SOURCE_DB_NAME "$db_name"
    set_secret SOURCE_DB_USER "$db_user"
    set_secret SOURCE_DB_PASSWORD "$db_password"
    steps_written=1
    {
      echo; echo "1. Create the read-only database user on the production server."
      if [ "$host" = forge ]; then cat <<EOF

In Forge: open the server, Database, add a database user. In "New database user":
  Name:               $db_user
  Password:           $db_password
                      (paste this one; "Generate password" would not match the GitHub secret)
  Grant access to:    tick $db_name and nothing else
  Read-only access?:  on

Or, with SQL as a MySQL admin:
EOF
      else echo; echo "As a MySQL admin:"; fi
      cat <<EOF

CREATE USER '$db_user'@'$db_host' IDENTIFIED BY '$db_password';
GRANT SELECT ON \`$db_name\`.* TO '$db_user'@'$db_host';
EOF
    } >> "$steps"
  fi
fi

if [ -n "$missing_ssh" ]; then
  echo; echo "SSH tunnel: host and user (flags, or asked in a terminal), then a key pair is generated."
  explain SOURCE_SSH_HOST
  ssh_host="$(ask "Production server SSH host or IP" "" "$ssh_host")"
  explain SOURCE_SSH_USER
  # Only Forge has a conventional login; elsewhere the user must be given.
  ssh_user="$(ask "SSH user" "$([ "$host" = forge ] && echo forge || true)" "$ssh_user")"
  if [ -z "$ssh_host" ]; then
    for name in $missing_ssh; do say todo "secret $name" "skipped, no SSH host given"; done
  elif [ -z "$ssh_user" ]; then
    for name in $missing_ssh; do say todo "secret $name" "skipped, no SSH user given"; done
  else
    keydir="$(mktemp -d)"
    ssh-keygen -q -t ed25519 -N "" -C "craft-ci snapshot ${repo#*/}" -f "$keydir/key"
    set_secret SOURCE_SSH_HOST "$ssh_host"
    set_secret SOURCE_SSH_USER "$ssh_user"
    steps_written=1
    gh secret set SOURCE_SSH_KEY --repo "$repo" < "$keydir/key"
    say ok "secret SOURCE_SSH_KEY" "set"
    cat >> "$steps" <<EOF

2. Add this public key for the user $ssh_user on $ssh_host.
$([ "$host" != forge ] || echo "In Forge: open the server, SSH Keys, add a key, and choose the user $ssh_user if asked.")

$(cat "$keydir/key.pub")
EOF
    rm -rf "$keydir"
  fi
fi

if [ -n "$steps" ] && [ "$steps_written" = 0 ]; then
  rm -rf "$(dirname "$steps")"
elif [ -n "$steps" ]; then
  echo
  echo "       Open it with: less $steps"
  echo "       It holds the database password, so delete it when the steps are done. Then run the Snapshot workflow once."
  say note "server setup" "two steps to do on the production server are in $steps"
fi
exit "$status"
