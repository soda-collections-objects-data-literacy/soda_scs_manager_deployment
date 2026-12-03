#!/bin/bash

# Give the SCS Manager the Nextcloud app password it mounts project folders with.
#
# The post-installation hook 50-create-project-mount-user.sh creates the
# service account (default scs-jupyter). This script asks it for one app
# password, writes it as NEXTCLOUD_PROJECT_MOUNT_APP_PASSWORD into .env and
# recreates the manager container so it sees the value. Without it the manager
# skips every project mount ("NEXTCLOUD_PROJECT_MOUNT_APP_PASSWORD is not set").
#
# Usage:
#   01_scripts/scs-nextcloud-stack/setup-project-mount-password.bash [--force] [--no-restart]
#
# Without --force nothing happens when .env already has a password: every run
# creates another app password (revoke old ones in the Nextcloud settings of
# the account). The password is never printed.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
ENV_FILE="${ROOT_DIR}/.env"
ENV_KEY="NEXTCLOUD_PROJECT_MOUNT_APP_PASSWORD"
HOOK="/docker-entrypoint-hooks.d/post-installation/50-create-project-mount-user.sh"
MANAGER_SERVICE="manager--drupal--app"

# shellcheck source=/dev/null
source "${SCRIPT_DIR}/../global/scs-container-names.bash"

FORCE=0
RESTART=1
for arg in "$@"; do
  case "${arg}" in
    --force) FORCE=1 ;;
    --no-restart) RESTART=0 ;;
    *) echo "Unknown option: ${arg}" >&2; exit 2 ;;
  esac
done

if [ ! -f "${ENV_FILE}" ]; then
  echo "Error: ${ENV_FILE} not found." >&2
  exit 1
fi
current="$(sed -n "s/^${ENV_KEY}=//p" "${ENV_FILE}" | tail -n 1)"
if [ -n "${current}" ] && [ "${FORCE}" -ne 1 ]; then
  # The value may be in .env but not yet in the running manager (set by hand,
  # or written with --no-restart).
  if docker exec "${MANAGER_SERVICE}" printenv "${ENV_KEY}" >/dev/null 2>&1; then
    echo "${ENV_KEY} is already set in .env and the manager; nothing to do (--force creates a new one)."
  elif [ "${RESTART}" -eq 1 ]; then
    echo "${ENV_KEY} is in .env but not in the manager; recreating it."
    (cd "${ROOT_DIR}" && docker compose up -d "${MANAGER_SERVICE}")
  else
    echo "${ENV_KEY} is in .env but not in the manager. Recreate it: docker compose up -d ${MANAGER_SERVICE}"
  fi
  exit 0
fi

echo "Creating an app password for the project mount account..."
# occ prints "app password:" and the token as its last line. The Nextcloud
# container does not get the account names from .env, so pass them here; the
# Manager signs in with NEXTCLOUD_PROJECT_MOUNT_USER.
password="$(docker exec -u www-data -e CREATE_APP_PASSWORD=1 \
  -e NEXTCLOUD_PROJECT_MOUNT_USER -e NEXTCLOUD_PROJECT_MOUNT_GROUP \
  "${SCS_CONTAINER_NEXTCLOUD}" bash "${HOOK}" | tail -n 1)"
if [ -z "${password}" ] || [[ "${password}" == *" "* ]]; then
  echo "Error: the hook returned no usable app password." >&2
  exit 1
fi

if grep -q "^${ENV_KEY}=" "${ENV_FILE}"; then
  sed -i "s|^${ENV_KEY}=.*|${ENV_KEY}=${password}|" "${ENV_FILE}"
else
  printf '%s=%s\n' "${ENV_KEY}" "${password}" >> "${ENV_FILE}"
fi
echo "${ENV_KEY} written to .env."

if [ "${RESTART}" -eq 1 ]; then
  (cd "${ROOT_DIR}" && docker compose up -d "${MANAGER_SERVICE}")
else
  echo "Recreate the manager to use it: docker compose up -d ${MANAGER_SERVICE}"
fi
