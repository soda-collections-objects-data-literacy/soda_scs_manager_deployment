#!/bin/bash

set -euo pipefail

# Docker DNS names from .env (naming migration).
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../global/scs-container-names.bash"

echo "Checking if required environment variables are set..."

# Validate that all environment variables used in the template are set and not empty
# Note: Variables like ${role_*}, ${client_*}, ${authBaseUrl}, ${authAdminUrl}, ${*ScopeConsentText}, ${client_id}
# are Keycloak internal variables that Keycloak substitutes itself, not envsubst.
required_vars=(
    "SCS_DB_ROOT_PASSWORD"
    "JUPYTERHUB_CLIENT_SECRET"
    "JUPYTERHUB_DOMAIN"
    "KC_DB_NAME"
    "KC_DB_PASSWORD"
    "KC_DB_USERNAME"
    "KC_ADMIN_GROUPS"
    "KC_USER_GROUPS"
    "SCS_PLATFORM_ADMIN_EMAIL"
    "SCS_PLATFORM_ADMIN_PASSWORD"
    "KC_DIDMOS_CLIENT_ID"
    "KC_DIDMOS_CLIENT_SECRET"
    "KC_REALM"
    "NEXTCLOUD_CLIENT_SECRET"
    "NEXTCLOUD_NEXTCLOUD_DOMAIN"
    "SCS_MANAGER_CLIENT_SECRET"
    "SCS_MANAGER_DOMAIN"
    "SCS_DOCS_DOMAIN"
    "SCS_DOCS_CLIENT_SECRET"
    "WEBPROTEGE_WEBPROTEGE_DOMAIN"
    "WEBPROTEGE_OIDC_CLIENT_SECRET"
)

for var in "${required_vars[@]}"; do
    if [ -z "${!var}" ]; then
        echo "Error: ${var} environment variable is not set or is empty."
        exit 1
    fi
done

# These values are written into JSON strings by envsubst. A quote, backslash,
# dollar sign or line break would break the realm file or expand again.
for var in SCS_PLATFORM_ADMIN_EMAIL SCS_PLATFORM_ADMIN_PASSWORD KC_ADMIN_GROUPS KC_USER_GROUPS; do
    if [[ "${!var}" == *$'\n'* || "${!var}" == *'"'* || "${!var}" == *$'\\'* || "${!var}" == *'$'* || "${!var}" == *','* ]]; then
        echo "Error: ${var} must not contain a double quote, backslash, dollar sign, comma or line break."
        exit 1
    fi
done

echo "All required environment variables are set."

if [[ "${KC_ADMIN_GROUPS}" != "admin" ]]; then
    echo "Warning: KC_ADMIN_GROUPS is \"${KC_ADMIN_GROUPS}\", not \"admin\". Its members get no admin rights in Drive (Nextcloud), and Drive removes admin rights given there by hand at their next login. See the post-configuration checklist, \"Platform admin scs_manager\"." >&2
fi

echo "Creating Keycloak database and user..."

# Create Keycloak database and user.
docker exec "${SCS_CONTAINER_DATABASE}" mariadb -u root -p"${SCS_DB_ROOT_PASSWORD}" -e "CREATE DATABASE IF NOT EXISTS ${KC_DB_NAME};"
docker exec "${SCS_CONTAINER_DATABASE}" mariadb -u root -p"${SCS_DB_ROOT_PASSWORD}" -e "CREATE USER IF NOT EXISTS '${KC_DB_USERNAME}'@'%' IDENTIFIED BY '${KC_DB_PASSWORD}';"
docker exec "${SCS_CONTAINER_DATABASE}" mariadb -u root -p"${SCS_DB_ROOT_PASSWORD}" -e "GRANT ALL PRIVILEGES ON ${KC_DB_NAME}.* TO '${KC_DB_USERNAME}'@'%';"
docker exec "${SCS_CONTAINER_DATABASE}" mariadb -u root -p"${SCS_DB_ROOT_PASSWORD}" -e "FLUSH PRIVILEGES;"

echo "Keycloak database and user created successfully."

echo "Creating OpenID Connect client realm file for ${KC_REALM}..."
# Create OpenID Connect client config file.
# Only substitute environment variables that are actually used in the template.
# Keycloak internal variables (${role_*}, ${client_*}, ${authBaseUrl}, etc.) are handled by Keycloak itself.
# Ensure output directory exists
mkdir -p keycloak/import
envsubst '${KC_REALM} ${KC_ADMIN_GROUPS} ${KC_USER_GROUPS} ${SCS_PLATFORM_ADMIN_EMAIL} ${SCS_PLATFORM_ADMIN_PASSWORD} ${JUPYTERHUB_DOMAIN} ${NEXTCLOUD_NEXTCLOUD_DOMAIN} ${SCS_MANAGER_DOMAIN} ${SCS_DBMS_DOMAIN} ${SCS_DOCS_DOMAIN} ${JUPYTERHUB_CLIENT_SECRET} ${NEXTCLOUD_CLIENT_SECRET} ${SCS_MANAGER_CLIENT_SECRET} ${SCS_DBMS_CLIENT_SECRET} ${SCS_DOCS_CLIENT_SECRET} ${KC_DIDMOS_CLIENT_SECRET} ${KC_DIDMOS_CLIENT_ID} ${WEBPROTEGE_WEBPROTEGE_DOMAIN} ${WEBPROTEGE_OIDC_CLIENT_SECRET}' < 00_custom_configs/keycloak/templates/realm/scs-realm.json.tpl > "keycloak/import/${KC_REALM}.json"

echo "OpenID Connect client config file created successfully."
echo "The import includes the platform admin scs_manager. Keycloak imports a realm only on an empty start; for an existing realm run 01_scripts/keycloak/ensure-platform-admin.bash."
