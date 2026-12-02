#!/bin/bash

set -euo pipefail

# Docker DNS names from .env (naming migration).
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../global/scs-container-names.bash"

# Check if SCS_DB_ROOT_PASSWORD is set.
if [ -z "${SCS_DB_ROOT_PASSWORD}" ]; then
    echo "Error: SCS_DB_ROOT_PASSWORD environment variable is not set."
    exit 1
fi

# Check if NEXTCLOUD_DB_PASSWORD is set.
if [ -z "${NEXTCLOUD_DB_PASSWORD}" ]; then
    echo "Error: NEXTCLOUD_DB_PASSWORD environment variable is not set."
    exit 1
fi

# Check if NEXTCLOUD_DB_NAME is set.
if [ -z "${NEXTCLOUD_DB_NAME}" ]; then
    echo "NEXTCLOUD_DB_NAME environment variable is not set. Using default value: ${NEXTCLOUD_DB_NAME}"
fi

# Check if NEXTCLOUD_DB_USER is set.
if [ -z "${NEXTCLOUD_DB_USER}" ]; then
    echo "NEXTCLOUD_DB_USER environment variable is not set. Using default value: ${NEXTCLOUD_DB_USER}"
fi

# Check if NEXTCLOUD_DB_PASSWORD is set.
if [ -z "${NEXTCLOUD_DB_PASSWORD}" ]; then
    echo "Error: NEXTCLOUD_DB_PASSWORD environment variable is not set."
    exit 1
fi

# Create Nextcloud database.
echo "Creating Nextcloud database..."
docker exec "${SCS_CONTAINER_DATABASE}" mariadb -u root -p"${SCS_DB_ROOT_PASSWORD}" -e "CREATE DATABASE IF NOT EXISTS ${NEXTCLOUD_DB_NAME};"
echo "Nextcloud database created successfully."

echo "Creating Nextcloud user..."
docker exec "${SCS_CONTAINER_DATABASE}" mariadb -u root -p"${SCS_DB_ROOT_PASSWORD}" -e "CREATE USER IF NOT EXISTS '${NEXTCLOUD_DB_USER}'@'%' IDENTIFIED BY '${NEXTCLOUD_DB_PASSWORD}';"
echo "Nextcloud user created successfully."

echo "Granting privileges..."
docker exec "${SCS_CONTAINER_DATABASE}" mariadb -u root -p"${SCS_DB_ROOT_PASSWORD}" -e "GRANT ALL PRIVILEGES ON ${NEXTCLOUD_DB_NAME}.* TO '${NEXTCLOUD_DB_USER}'@'%';"
echo "Privileges granted successfully."

echo "Flushing privileges..."
docker exec "${SCS_CONTAINER_DATABASE}" mariadb -u root -p"${SCS_DB_ROOT_PASSWORD}" -e "FLUSH PRIVILEGES;"

echo "Nextcloud database and user created successfully."

# The override bind-mounts scs_manager_integration inside custom_apps. On an
# empty volume Docker then creates custom_apps as root, the image skips the
# non-empty directory, and every app install fails. Prepare it for www-data
# (uid 33) before the first start; an existing install is only touched when
# custom_apps still belongs to root.
NEXTCLOUD_VOLUME="nextcloud-data"
NEXTCLOUD_UID=33
REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
if ! docker volume inspect "${NEXTCLOUD_VOLUME}" >/dev/null 2>&1; then
    echo "Creating the Nextcloud volume ${NEXTCLOUD_VOLUME}..."
    (cd "${REPO_ROOT}" && docker compose up --no-start --no-deps nextcloud--nextcloud--app)
fi
echo "Preparing custom_apps in ${NEXTCLOUD_VOLUME} for www-data..."
docker run --rm -v "${NEXTCLOUD_VOLUME}:/html" alpine:3.20 sh -c "
    if [ ! -e /html/version.php ]; then chown ${NEXTCLOUD_UID}:${NEXTCLOUD_UID} /html; fi
    mkdir -p /html/custom_apps
    if [ \"\$(stat -c %u /html/custom_apps)\" = 0 ]; then
        chown ${NEXTCLOUD_UID}:${NEXTCLOUD_UID} /html/custom_apps
        echo 'custom_apps now belongs to www-data.'
    fi
"
