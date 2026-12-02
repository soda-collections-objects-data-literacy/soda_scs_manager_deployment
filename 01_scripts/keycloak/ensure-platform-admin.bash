#!/usr/bin/env bash
# Creates the platform admin scs_manager in an already imported application
# realm and puts them in KC_ADMIN_GROUPS and KC_USER_GROUPS. A first Keycloak
# start imports the same user from the realm template. This script does not
# change the password of an existing user.

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/../.." && pwd)"
cd "${repo_root}"

set -a
# shellcheck disable=SC1091
source .env
set +a
# shellcheck source=../global/scs-container-names.bash
source "${repo_root}/01_scripts/global/scs-container-names.bash"

platform_admin_username="scs_manager"

required_vars=(
  KC_BOOTSTRAP_ADMIN_USERNAME
  KC_BOOTSTRAP_ADMIN_PASSWORD
  KC_REALM
  KC_ADMIN_GROUPS
  KC_USER_GROUPS
  SCS_PLATFORM_ADMIN_EMAIL
  SCS_PLATFORM_ADMIN_PASSWORD
)

for var in "${required_vars[@]}"; do
  if [[ -z "${!var:-}" ]]; then
    echo "Error: ${var} is empty." >&2
    exit 1
  fi
done

# Same limits as keycloak/pre-install.sh: both paths must accept one password.
for var in SCS_PLATFORM_ADMIN_EMAIL SCS_PLATFORM_ADMIN_PASSWORD KC_ADMIN_GROUPS KC_USER_GROUPS; do
  if [[ "${!var}" == *$'\n'* || "${!var}" == *'"'* || "${!var}" == *$'\\'* || "${!var}" == *'$'* || "${!var}" == *','* ]]; then
    echo "Error: ${var} must not contain a double quote, backslash, dollar sign, comma or line break." >&2
    exit 1
  fi
done

if [[ "${KC_ADMIN_GROUPS}" != "admin" ]]; then
  echo "Warning: KC_ADMIN_GROUPS is \"${KC_ADMIN_GROUPS}\", not \"admin\". Its members get no admin rights in Drive (Nextcloud), and Drive removes admin rights given there by hand at their next login. See the post-configuration checklist, \"Platform admin scs_manager\"." >&2
fi

docker exec -i \
  -e KC_BOOTSTRAP_ADMIN_USERNAME \
  -e KC_BOOTSTRAP_ADMIN_PASSWORD \
  -e KC_REALM \
  -e KC_ADMIN_GROUPS \
  -e KC_USER_GROUPS \
  -e SCS_PLATFORM_ADMIN_EMAIL \
  -e SCS_PLATFORM_ADMIN_PASSWORD \
  -e PLATFORM_ADMIN_USERNAME="${platform_admin_username}" \
  "${SCS_CONTAINER_KEYCLOAK}" \
  bash -s <<'EOS'
set -euo pipefail

# The admin password reaches kcadm through KC_CLI_PASSWORD, not as an
# argument that ps would show. One login stores a token for the calls below.
kcadm_config="$(mktemp)"
trap 'rm -f "${kcadm_config}"' EXIT
KC_CLI_PASSWORD="${KC_BOOTSTRAP_ADMIN_PASSWORD}" /opt/keycloak/bin/kcadm.sh config credentials \
  --config "${kcadm_config}" \
  --server http://127.0.0.1:8080 \
  --realm master \
  --user "${KC_BOOTSTRAP_ADMIN_USERNAME}"

kc() {
  /opt/keycloak/bin/kcadm.sh "$@" --config "${kcadm_config}"
}

# First column is the id. A header row ("id,username") does not match the name.
# The Keycloak image has no awk.
id_for_name() {
  local csv="$1"
  local wanted="$2"
  local id name
  while IFS=',' read -r id name _; do
    name="${name//$'\r'/}"
    if [[ "${name}" == "${wanted}" ]]; then
      printf '%s\n' "${id}"
      return 0
    fi
  done <<<"${csv}"
  return 0
}

user_csv="$(kc get users -r "${KC_REALM}" -q "username=${PLATFORM_ADMIN_USERNAME}" --fields id,username --format csv --noquotes)"
user_id="$(id_for_name "${user_csv}" "${PLATFORM_ADMIN_USERNAME}")"
created=0

if [[ -z "${user_id}" ]]; then
  # User and password in one request: a password the realm policy rejects
  # leaves no user without a password behind. The JSON goes through stdin
  # (printf is a builtin), so ps does not show the password. The values were
  # checked above for quotes, backslashes and dollar signs.
  printf '{"username":"%s","enabled":true,"emailVerified":true,"email":"%s","firstName":"SCS","lastName":"Manager","credentials":[{"type":"password","value":"%s","temporary":false}]}' \
    "${PLATFORM_ADMIN_USERNAME}" "${SCS_PLATFORM_ADMIN_EMAIL}" "${SCS_PLATFORM_ADMIN_PASSWORD}" \
    | kc create users -r "${KC_REALM}" -f - >/dev/null
  user_csv="$(kc get users -r "${KC_REALM}" -q "username=${PLATFORM_ADMIN_USERNAME}" --fields id,username --format csv --noquotes)"
  user_id="$(id_for_name "${user_csv}" "${PLATFORM_ADMIN_USERNAME}")"
  if [[ -z "${user_id}" ]]; then
    echo "Error: created ${PLATFORM_ADMIN_USERNAME} but could not read the user id." >&2
    exit 1
  fi
  created=1
fi

ensure_group() {
  local group_name="$1"
  local group_csv group_id member_csv
  group_csv="$(kc get groups -r "${KC_REALM}" -q "search=${group_name}" --fields id,name --format csv --noquotes)"
  group_id="$(id_for_name "${group_csv}" "${group_name}")"
  if [[ -z "${group_id}" ]]; then
    echo "Error: Keycloak group ${group_name} does not exist in realm ${KC_REALM}." >&2
    exit 1
  fi
  member_csv="$(kc get "users/${user_id}/groups" -r "${KC_REALM}" --fields id,name --format csv --noquotes)"
  if [[ -n "$(id_for_name "${member_csv}" "${group_name}")" ]]; then
    return 0
  fi
  kc update "users/${user_id}/groups/${group_id}" -r "${KC_REALM}" \
    -s "realm=${KC_REALM}" -s "userId=${user_id}" -s "groupId=${group_id}" -n >/dev/null
}

ensure_group "${KC_ADMIN_GROUPS}"
ensure_group "${KC_USER_GROUPS}"

if [[ "${created}" -eq 1 ]]; then
  echo "Created ${PLATFORM_ADMIN_USERNAME} in realm ${KC_REALM} and added both groups."
else
  echo "${PLATFORM_ADMIN_USERNAME} already exists in realm ${KC_REALM}. Password left unchanged. Group membership ensured."
fi
EOS
