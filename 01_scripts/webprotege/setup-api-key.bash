#!/bin/bash

# Give the SCS Manager a WebProtégé API key that may create projects.
#
# Creates (or updates) the WebProtégé service account with the application role
# ProjectCreator, generates an API key for it and stores the key in the manager
# settings (webprotege.generalSettings.apiKey). The key is never printed.
#
# Usage:
#   01_scripts/webprotege/setup-api-key.bash [--account <name>] [--force]
#
# Without --force nothing happens when the manager already has a key, because
# every run creates another valid key. Needs the WebProtégé image with the CLI
# commands create-service-account and generate-api-key --user.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Docker DNS names from .env (naming migration).
# shellcheck source=/dev/null
source "${SCRIPT_DIR}/../global/scs-container-names.bash"

ACCOUNT="scs-manager"
FORCE=0
API_KEY_SETTING="webprotege.generalSettings.apiKey"
CLI=(docker exec "${SCS_CONTAINER_WEBPROTEGE}" java -jar /webprotege-cli.jar)

while [ $# -gt 0 ]; do
  case "$1" in
    --account) ACCOUNT="${2:?--account needs a name}"; shift 2 ;;
    --force) FORCE=1; shift ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

current_key="$(docker exec "${SCS_CONTAINER_MANAGER}" drush config:get soda_scs_manager.settings "${API_KEY_SETTING}" --format=string 2>/dev/null || true)"
if [ -n "${current_key}" ] && [ "${FORCE}" -ne 1 ]; then
  echo "The manager already has a WebProtégé API key; nothing to do (--force replaces it)."
  exit 0
fi

echo "Setting up the WebProtégé service account ${ACCOUNT} (role ProjectCreator)..."
"${CLI[@]}" create-service-account --user "${ACCOUNT}"

echo "Generating an API key and storing it in the manager settings..."
# The CLI sends JVM warnings to stdout as well; the key is the last line.
key="$("${CLI[@]}" generate-api-key --user "${ACCOUNT}" --purpose "SCS Manager" --quiet | tail -n 1)"
if [ -z "${key}" ] || [[ "${key}" == *" "* ]]; then
  echo "Error: generate-api-key returned no usable key." >&2
  exit 1
fi
docker exec "${SCS_CONTAINER_MANAGER}" drush config:set soda_scs_manager.settings "${API_KEY_SETTING}" "${key}" -y >/dev/null
echo "Done. Check with: docker exec ${SCS_CONTAINER_MANAGER} drush scs:check"
