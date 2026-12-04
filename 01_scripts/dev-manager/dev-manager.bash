#!/usr/bin/env bash
# dev-manager: an isolated SCS Manager for frontend development, at
# https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>. Dev hosts only.
#
# Usage:
#   01_scripts/dev-manager/dev-manager.bash up            # create or start it
#   01_scripts/dev-manager/dev-manager.bash down          # remove it with its database and volumes
#   01_scripts/dev-manager/dev-manager.bash drush <args>  # drush in its Drupal container
#   01_scripts/dev-manager/dev-manager.bash logs          # follow its logs
#
# The first `up` writes dev-manager.env (git-ignored) with generated
# passwords; the admin account is "admin" with DEV_MANAGER_ADMIN_PASSWORD.
# From the root .env it reads only SCS_SUBDOMAIN, SCS_BASE_DOMAIN,
# SCS_MANAGER_IMAGE_VERSION and SCS_MANAGER_DEV_UID/GID: no service
# credentials reach the instance. Module and theme are the host clones when
# both exist, otherwise the image's. fake_soda_scs_manager is enabled when the
# module ships it.
# Docs: docs/en/technical/initial-setup/dev-manager.md

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COMPOSE_DIR="${ROOT}/00_custom_configs/dev-manager"
ENV_FILE="${ROOT}/dev-manager.env"
ROOT_ENV="${ROOT}/.env"
DRUPAL_SERVICE="dev-manager--drupal--app"
MODULE_CLONE="${ROOT}/scs-manager-stack/volumes/drupal-root/web/modules/custom/soda_scs_manager"
THEME_CLONE="${ROOT}/scs-manager-stack/volumes/drupal-root/web/themes/custom/scs_custom_theme"
FAKE_MODULE="fake_soda_scs_manager"

usage() {
  sed -n '5,9p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
}

# One value from the root .env, without quotes; empty when unset.
root_env() {
  sed -n "s/^$1=//p" "${ROOT_ENV}" | tail -n 1 | tr -d "\"'"
}

load_settings() {
  [[ -f "${ROOT_ENV}" ]] || { echo "Error: ${ROOT_ENV} not found." >&2; exit 1; }
  local subdomain base
  subdomain="$(root_env SCS_SUBDOMAIN)"
  base="$(root_env SCS_BASE_DOMAIN)"
  [[ -n "${subdomain}" && -n "${base}" ]] || { echo "Error: SCS_SUBDOMAIN or SCS_BASE_DOMAIN is empty in .env." >&2; exit 1; }
  export DEV_MANAGER_DOMAIN="dev-manager.${subdomain}.${base}"
  export SCS_MANAGER_IMAGE_VERSION="${SCS_MANAGER_IMAGE_VERSION:-$(root_env SCS_MANAGER_IMAGE_VERSION)}"
  export SCS_MANAGER_DEV_UID="${SCS_MANAGER_DEV_UID:-$(root_env SCS_MANAGER_DEV_UID)}"
  export SCS_MANAGER_DEV_GID="${SCS_MANAGER_DEV_GID:-$(root_env SCS_MANAGER_DEV_GID)}"
}

ensure_env_file() {
  [[ -f "${ENV_FILE}" ]] && return 0
  echo "Writing ${ENV_FILE} with new passwords..."
  umask 077
  {
    echo "# dev-manager (01_scripts/dev-manager/dev-manager.bash). Local only, never commit."
    echo "DEV_MANAGER_DB_PASSWORD=$(openssl rand -hex 24)"
    echo "DEV_MANAGER_DB_ROOT_PASSWORD=$(openssl rand -hex 24)"
    echo "DEV_MANAGER_ADMIN_PASSWORD=$(openssl rand -hex 12)"
  } > "${ENV_FILE}"
}

compose() {
  local files=(-f "${COMPOSE_DIR}/docker-compose.yml")
  if [[ -d "${MODULE_CLONE}" && -d "${THEME_CLONE}" ]]; then
    files+=(-f "${COMPOSE_DIR}/docker-compose.binds.yml")
  fi
  # Explicit files: COMPOSE_FILE of the main stack must not apply here.
  docker compose --project-directory "${COMPOSE_DIR}" --env-file "${ENV_FILE}" "${files[@]}" "$@"
}

drush_in() {
  compose exec -T "${DRUPAL_SERVICE}" drush "$@"
}

enable_fake_module() {
  local status
  status="$(drush_in pm:list --type=module --format=list --fields=name,status 2>/dev/null | grep "^${FAKE_MODULE}" || true)"
  if [[ -z "${status}" ]]; then
    echo "WARNING: ${FAKE_MODULE} is not in the code: service actions fail (no credentials) instead of answering with fake data." >&2
  elif ! drush_in pm:list --status=enabled --type=module --field=name | grep -qx "${FAKE_MODULE}"; then
    echo "Enabling ${FAKE_MODULE}..."
    drush_in en "${FAKE_MODULE}" -y
  fi
}

cmd_up() {
  ensure_env_file
  if [[ ! -d "${MODULE_CLONE}" || ! -d "${THEME_CLONE}" ]]; then
    echo "No module and theme clones under scs-manager-stack/volumes/drupal-root: using the image's code."
  fi
  # The first start installs the site, which takes several minutes.
  compose up -d --wait --wait-timeout 1200
  enable_fake_module
  echo "dev-manager: https://${DEV_MANAGER_DOMAIN} (user admin, password DEV_MANAGER_ADMIN_PASSWORD in ${ENV_FILE})"
}

cmd_down() {
  [[ -f "${ENV_FILE}" ]] || { echo "No ${ENV_FILE}: nothing to remove."; return 0; }
  compose down --volumes --remove-orphans
}

[[ $# -ge 1 ]] || usage
load_settings
action="$1"
shift
case "${action}" in
  up) cmd_up ;;
  down) cmd_down ;;
  drush) ensure_env_file; drush_in "$@" ;;
  logs) ensure_env_file; compose logs -f "$@" ;;
  *) usage ;;
esac
