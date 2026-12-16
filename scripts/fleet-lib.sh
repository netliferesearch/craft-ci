#!/usr/bin/env bash
# Shared helpers for the fleet scripts. Source it; it runs nothing by itself.
#   1Password: FLEET_OP_ITEM and FLEET_OP_ACCOUNT defaults, and op_get NAME.
#   Organisation: what the GitHub organisation provides to a repo, read through the repo's
#   organization-secrets and organization-variables endpoints. A failure (403 when the token may
#   not see them) means "not visible", never "absent".

FLEET_OP_ITEM="${FLEET_OP_ITEM:-op://tek_admin/Craft Fleet CI}"
FLEET_OP_ACCOUNT="${FLEET_OP_ACCOUNT:-netlife.1password.com}"

# The value of one field of the shared item on stdout, empty when it cannot be read.
op_get() { # NAME
  op read --account "$FLEET_OP_ACCOUNT" "$FLEET_OP_ITEM/$1" 2>/dev/null || true
}

# Read the organisation's secret and variable names visible to <owner>/<repo>.
# Sets org_secrets, org_secrets_ok, org_vars, org_vars_ok.
org_secrets="" org_vars="" org_secrets_ok=0 org_vars_ok=0
fleet_org_load() { # repo
  org_secrets_ok=1 org_vars_ok=1
  org_secrets="$(gh api "repos/$1/actions/organization-secrets?per_page=100" 2>/dev/null)" || org_secrets_ok=0
  org_vars="$(gh api "repos/$1/actions/organization-variables?per_page=100" 2>/dev/null)" || org_vars_ok=0
  return 0
}

# Succeeds when the organisation provides the secret (kind=secret) or variable (kind=variable).
fleet_org_has() { # kind name
  local org ok
  if [ "$1" = secret ]; then org="$org_secrets" ok="$org_secrets_ok"; else org="$org_vars" ok="$org_vars_ok"; fi
  [ "$ok" = 1 ] && jq -e --arg n "$2" 'any((.secrets // .variables // [])[]; .name == $n)' <<<"$org" >/dev/null
}

# Succeeds when a GitHub App supplies the Renovate token: the RENOVATE_APP_CLIENT_ID variable and
# the RENOVATE_APP_PRIVATE_KEY secret are each visible on the repo or at organisation level. The
# caller defines `where kind name`, printing "repo", "org" or nothing (onboard.sh and
# onboard-secrets.sh both do), so the rule lives here once.
fleet_app_visible() {
  [ -n "$(where variable RENOVATE_APP_CLIENT_ID)" ] && [ -n "$(where secret RENOVATE_APP_PRIVATE_KEY)" ]
}

# Succeeds when the shared item itself can be opened (no field values are read or printed).
fleet_item_readable() {
  local ref="${FLEET_OP_ITEM#op://}"
  op item get "${ref#*/}" --vault "${ref%%/*}" --account "$FLEET_OP_ACCOUNT" --format json >/dev/null 2>&1
}
