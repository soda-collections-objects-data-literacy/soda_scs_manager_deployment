#!/bin/bash
# SODa SCS manager deployment starter script
# This script ensures prerequisites, copies configs, starts database, and executes pre-install scripts.

set -euo pipefail

# Get the repo root and script directories
export REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export CONFIG_DIR="$REPO_ROOT/00_custom_configs"
SCRIPTS_DIR="$REPO_ROOT/01_scripts"

# Runs all scripts within base_dir that are named script_name
run_scripts() {
    local script_name="$1"
    local base_dir="$2"
    local count=0

    if [[ -z "$script_name" ]]; then
        echo "Usage: run_scripts <script_name> [base_dir]"
        return 1
    fi

    while IFS= read -r -d '' script; do
        ((count++))
        local dir="$(basename "$(dirname "$script")")"
        local name="$dir/$(basename "$script")"
        local prefix="[$dir]"
        echo "Executing $name..."
        bash "$script" 2>&1 | sed "s|^|$prefix |"
        if [ "${PIPESTATUS[0]}" -eq 0 ]; then
          echo "=> Successfully executed $name"

        else
          echo "$prefix => Failed executing: $name"
          return 1
        fi
        echo ""

      done < <(find "$base_dir" -type f -name "$script_name" -print0)

    echo "Finished running all $count $script_name scripts in $base_dir!"
}


echo "=========================================="
echo "SODa SCS Manager Deployment Setup"
echo "=========================================="
echo ""

# Step 1: Check prerequisites
echo "Step 1: Checking prerequisites..."
echo "----------------------------------------"

# TODO: also check for executables: curl, jq, envsubst?

# Check if .env file exists
if [ ! -f .env ]; then
    echo "Error: .env file not found!"
    echo "Please copy example-env to .env and configure it:"
    echo "  cp example-env .env"
    echo "  vim .env"
    exit 1
fi
echo ".env file found..."

# Load environment variables
echo "Loading environment variables from .env..."
set -a
source .env
set +a
echo "Environment variables loaded"
echo ""

# Docker DNS names (SCS_CONTAINER_*); defaults match current compose service names.
# shellcheck source=01_scripts/global/scs-container-names.bash
source "$SCRIPTS_DIR/global/scs-container-names.bash"

# Shared bind for Nextcloud FUSE mounts must be rshared before Docker starts
# consumers (see 01_scripts/global/setup-nextcloud-mounts.sh).
NEXTCLOUD_MOUNTS_ROOT="${NEXTCLOUD_MOUNTS_ROOT:-/var/lib/scs/nextcloud-mounts}"
echo "Checking Nextcloud mounts root propagation at ${NEXTCLOUD_MOUNTS_ROOT}..."
mount_target="$(findmnt -n -o TARGET --target "${NEXTCLOUD_MOUNTS_ROOT}" 2>/dev/null | head -1 || true)"
propagation="$(findmnt -n -o PROPAGATION --target "${NEXTCLOUD_MOUNTS_ROOT}" 2>/dev/null | head -1 || true)"
if [[ "${mount_target}" != "${NEXTCLOUD_MOUNTS_ROOT}" || "${propagation}" != *shared* ]]; then
  echo "Error: ${NEXTCLOUD_MOUNTS_ROOT} must be a self-bound shared mount (got target='${mount_target}', prop='${propagation}')."
  echo "Run: bash 01_scripts/global/setup-nextcloud-mounts.sh"
  echo "Or enable: sudo cp 01_scripts/global/scs-nextcloud-mounts.service /etc/systemd/system/ && sudo systemctl enable --now scs-nextcloud-mounts.service"
  exit 1
fi
echo "Nextcloud mounts root propagation OK (${propagation})"
echo ""

# Step 2: Update git repositories and submodules
echo "Step 2: Updating git repositories and submodules..."
echo "----------------------------------------"

echo "Updating main repository..."
git pull

# Check out the commits the deployment pins. Moving to branch tips (--remote)
# would deploy code the deployment never tested, e.g. another WebProtégé branch.
echo "Checking out the pinned submodule commits..."
git submodule update --init --recursive

echo "All repositories are up to date"
# TODO: this should fail when submodules cannot be initialized
echo ""


echo "Step 3: Starting database service..."
echo "----------------------------------------"

# Check if database container is already running (use main compose file)
if docker compose ps "${SCS_CONTAINER_DATABASE}" 2>/dev/null | grep -q "Up"; then
    echo "Database service is already running"
else
    echo "Starting database service (${SCS_CONTAINER_DATABASE})..."
    # Use only the main docker-compose.yml to start just the database service
    # This avoids loading all submodule compose files which may have missing env vars
    docker compose up -d "${SCS_CONTAINER_DATABASE}"

    if [ $? -ne 0 ]; then
        echo "Error: Failed to start database service."
        exit 1
    fi
    echo "Database service started"
fi
echo ""

echo "Step 4: Waiting for database to be ready..."
echo "----------------------------------------"

if [ -z "${SCS_DB_ROOT_PASSWORD}" ]; then
    echo "Error: SCS_DB_ROOT_PASSWORD not set. Aborting!"
    exit 1
fi

# Check if the database is ready
# Takes the number of attempts as argument
db_ready() {
  max_attempts=${1:-60}
  attempt=0
  db_ready=false

  while [ $attempt -lt $max_attempts ]; do
      # Check if container is running (use main compose file)
      if ! docker compose ps "${SCS_CONTAINER_DATABASE}" 2>/dev/null | grep -q "Up"; then
          attempt=$((attempt + 1))
          echo "  Waiting for database container to start... (attempt $attempt/$max_attempts)"
          sleep 2
          continue
      fi

      # Try to connect to database and verify root user exists
      # Use only main docker-compose.yml for exec commands too
      if docker compose exec "${SCS_CONTAINER_DATABASE}" mariadb -u root -p"${SCS_DB_ROOT_PASSWORD}" -e "SELECT 1;" >/dev/null 2>&1; then
          # Verify root user can connect (this confirms root user is created and database is healthy)
          if docker compose exec "${SCS_CONTAINER_DATABASE}" mariadb -u root -p"${SCS_DB_ROOT_PASSWORD}" -e "SHOW DATABASES;" >/dev/null 2>&1; then
              echo "Database is ready and root user is accessible"
              return 0
          fi
      fi
      attempt=$((attempt + 1))
      echo "  Waiting for database to accept connections... (attempt $attempt/$max_attempts)"
      sleep 2
  done
  return 1
}

if ! db_ready; then
  echo "Error: Database is not be fully ready. Aborting!"
  echo "You can check database logs with: docker compose logs ${SCS_CONTAINER_DATABASE}"
  exit 1
fi

echo ""
echo "Step 5: Executing pre-install scripts in $SCRIPTS_DIR..."
echo "----------------------------------------"

# Find and execute all pre-install scripts.
if ! run_scripts "pre-install.sh" "$SCRIPTS_DIR"; then

  echo ""
  echo "=========================================="
  echo "Setup failed! Check your configuration!"
  echo "=========================================="
  exit 1
fi

echo ""
echo "=========================================="
echo "Setup completed successfully!"
echo "=========================================="
echo ""
echo "Next steps:"
echo "1. Build the images first, so a failed build does not stop the start:"
echo "   docker compose build"
echo "2. Start all services:"
echo "   docker compose up -d"
echo ""
echo "3. Follow the post-configuration checklist (docs/en/technical/post-configuration/checklist.md)."
echo ""
