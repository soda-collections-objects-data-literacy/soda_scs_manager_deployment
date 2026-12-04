#!/usr/bin/env bash
# dev-manager: an isolated SCS Manager for frontend development, at
# https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>. Dev hosts and Prime.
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
# SCS_MANAGER_IMAGE_VERSION, SCS_MANAGER_DEV_UID/GID, KC_REALM and
# KC_ADMIN_GROUPS: no service credentials reach the instance. Module and theme
# are host clones when both exist (DEV_MANAGER_MODULE_DIR/THEME_DIR in
# dev-manager.env, by default the main Manager's development clones),
# otherwise the image's. With DEV_MANAGER_OIDC_CLIENT_SECRET in
# dev-manager.env a Keycloak login guards the route (Prime); without it the
# script starts only on a local name (.test, .localhost) or with
# DEV_MANAGER_ALLOW_NO_LOGIN=1.
# fake_soda_scs_manager is enabled when the module ships it.
# Docs: docs/en/technical/initial-setup/dev-manager.md

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COMPOSE_DIR="${ROOT}/00_custom_configs/dev-manager"
ENV_FILE="${ROOT}/dev-manager.env"
ROOT_ENV="${ROOT}/.env"
DRUPAL_SERVICE="dev-manager--drupal--app"
DEFAULT_MODULE_CLONE="${ROOT}/scs-manager-stack/volumes/drupal-root/web/modules/custom/soda_scs_manager"
DEFAULT_THEME_CLONE="${ROOT}/scs-manager-stack/volumes/drupal-root/web/themes/custom/scs_custom_theme"
FAKE_MODULE="fake_soda_scs_manager"

usage() {
  sed -n '5,9p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
}

# One value from an env file, without quotes; empty when unset.
file_env() {
  [[ -f "$1" ]] || return 0
  sed -n "s/^$2=//p" "$1" | tail -n 1 | tr -d "\"'"
}

root_env() {
  file_env "${ROOT_ENV}" "$1"
}

own_env() {
  file_env "${ENV_FILE}" "$1"
}

load_settings() {
  [[ -f "${ROOT_ENV}" ]] || { echo "Error: ${ROOT_ENV} not found." >&2; exit 1; }
  local subdomain base
  subdomain="$(root_env SCS_SUBDOMAIN)"
  base="$(root_env SCS_BASE_DOMAIN)"
  [[ -n "${subdomain}" && -n "${base}" ]] || { echo "Error: SCS_SUBDOMAIN or SCS_BASE_DOMAIN is empty in .env." >&2; exit 1; }
  export DEV_MANAGER_DOMAIN="dev-manager.${subdomain}.${base}"
  export SCS_MANAGER_IMAGE_VERSION="${SCS_MANAGER_IMAGE_VERSION:-$(root_env SCS_MANAGER_IMAGE_VERSION)}"
  # Owner of the files the container writes into the clones; dev-manager.env
  # can name a shared group on Prime.
  SCS_MANAGER_DEV_UID="$(own_env DEV_MANAGER_DEV_UID)"
  SCS_MANAGER_DEV_GID="$(own_env DEV_MANAGER_DEV_GID)"
  SCS_MANAGER_DEV_UID="${SCS_MANAGER_DEV_UID:-$(root_env SCS_MANAGER_DEV_UID)}"
  SCS_MANAGER_DEV_GID="${SCS_MANAGER_DEV_GID:-$(root_env SCS_MANAGER_DEV_GID)}"
  DEV_MANAGER_MODULE_DIR="$(own_env DEV_MANAGER_MODULE_DIR)"
  DEV_MANAGER_THEME_DIR="$(own_env DEV_MANAGER_THEME_DIR)"
  DEV_MANAGER_MODULE_DIR="${DEV_MANAGER_MODULE_DIR:-${DEFAULT_MODULE_CLONE}}"
  DEV_MANAGER_THEME_DIR="${DEV_MANAGER_THEME_DIR:-${DEFAULT_THEME_CLONE}}"
  export SCS_MANAGER_DEV_UID SCS_MANAGER_DEV_GID DEV_MANAGER_MODULE_DIR DEV_MANAGER_THEME_DIR
  export DEV_MANAGER_KC_HOST="auth.${subdomain}.${base}"
  DEV_MANAGER_KC_REALM="$(root_env KC_REALM)"
  DEV_MANAGER_ALLOWED_ROLES="$(own_env DEV_MANAGER_ALLOWED_ROLES)"
  DEV_MANAGER_ALLOWED_ROLES="${DEV_MANAGER_ALLOWED_ROLES:-$(root_env KC_ADMIN_GROUPS)}"
  export DEV_MANAGER_KC_REALM DEV_MANAGER_ALLOWED_ROLES
}

# Keycloak login only where the client secret is set (Prime).
sso_enabled() {
  [[ -n "$(own_env DEV_MANAGER_OIDC_CLIENT_SECRET)" ]]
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
    echo "# Keycloak login (Prime): the secret of the client https://${DEV_MANAGER_DOMAIN}."
    echo "#DEV_MANAGER_OIDC_CLIENT_SECRET="
    echo "# Keycloak realm role(s) let through, comma-separated; default KC_ADMIN_GROUPS."
    echo "#DEV_MANAGER_ALLOWED_ROLES="
    echo "# A dev host with a public name and no Keycloak client: 1 starts it without the login."
    echo "#DEV_MANAGER_ALLOW_NO_LOGIN="
    echo "DEV_MANAGER_OAUTH2_COOKIE_SECRET=$(openssl rand -hex 16)"
    echo "# Separate clones (Prime), absolute paths; default: the main Manager's development clones."
    echo "#DEV_MANAGER_MODULE_DIR="
    echo "#DEV_MANAGER_THEME_DIR="
    echo "# Owner of files the container writes into the clones; default from the root .env."
    echo "#DEV_MANAGER_DEV_UID="
    echo "#DEV_MANAGER_DEV_GID="
  } > "${ENV_FILE}"
}

# An env file from before the Keycloak login lacks the cookie secret.
ensure_cookie_secret() {
  [[ -n "$(own_env DEV_MANAGER_OAUTH2_COOKIE_SECRET)" ]] && return 0
  echo "DEV_MANAGER_OAUTH2_COOKIE_SECRET=$(openssl rand -hex 16)" >> "${ENV_FILE}"
}

check_sso_settings() {
  if ! sso_enabled; then
    # Without the Keycloak login only on a local name (.test, .localhost) or
    # when dev-manager.env says so: fail closed, whatever the host is.
    case "${DEV_MANAGER_DOMAIN}" in
      *.test | *.localhost) return 0 ;;
    esac
    [[ "$(own_env DEV_MANAGER_ALLOW_NO_LOGIN)" == "1" ]] && return 0
    echo "Error: ${DEV_MANAGER_DOMAIN} is a public name and ${ENV_FILE} has no DEV_MANAGER_OIDC_CLIENT_SECRET." >&2
    echo "Create the Keycloak client https://${DEV_MANAGER_DOMAIN} and set its secret there," >&2
    echo "or set DEV_MANAGER_ALLOW_NO_LOGIN=1 on a dev host that is not reachable from outside." >&2
    exit 1
  fi
  [[ -n "${DEV_MANAGER_KC_REALM}" && -n "${DEV_MANAGER_ALLOWED_ROLES}" ]] || {
    echo "Error: KC_REALM in .env, or the allowed roles (DEV_MANAGER_ALLOWED_ROLES / KC_ADMIN_GROUPS), is empty; the Keycloak login needs both." >&2
    exit 1
  }
}

compose() {
  local files=(-f "${COMPOSE_DIR}/docker-compose.yml")
  if [[ -d "${DEV_MANAGER_MODULE_DIR}" && -d "${DEV_MANAGER_THEME_DIR}" ]]; then
    files+=(-f "${COMPOSE_DIR}/docker-compose.binds.yml")
  fi
  if sso_enabled; then
    files+=(-f "${COMPOSE_DIR}/docker-compose.sso.yml")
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

# Drupal's development settings (/admin/config/development/settings): Twig
# without cache and no render cache, so template and CSS edits show without
# `drush cr`, which needs Docker rights.
enable_development_settings() {
  drush_in php:eval '\Drupal::keyValue("development_settings")->setMultiple(["twig_debug" => TRUE, "twig_cache_disable" => TRUE, "disable_rendered_output_cache_bins" => TRUE]);'
  drush_in cr >/dev/null
  echo "Development settings on: Twig debug, no Twig and render cache."
}

cmd_up() {
  ensure_env_file
  ensure_cookie_secret
  check_sso_settings
  if [[ -d "${DEV_MANAGER_MODULE_DIR}" && -d "${DEV_MANAGER_THEME_DIR}" ]]; then
    echo "Code: ${DEV_MANAGER_MODULE_DIR} and ${DEV_MANAGER_THEME_DIR}"
  else
    echo "No module and theme clones (${DEV_MANAGER_MODULE_DIR}, ${DEV_MANAGER_THEME_DIR}): using the image's code."
  fi
  if sso_enabled; then
    echo "Keycloak login: realm ${DEV_MANAGER_KC_REALM}, role(s) ${DEV_MANAGER_ALLOWED_ROLES}"
  fi
  # The first start installs the site, which takes several minutes.
  compose up -d --wait --wait-timeout 1200
  enable_fake_module
  enable_development_settings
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
