#!/usr/bin/env bash
# Tells the SCS Manager where its snapshot directory lives on the host.
#
# Helper containers (snapshots, restores, demo import) bind snapshot
# directories through the Docker API, which needs host paths. The manager
# translates /var/scs-manager/snapshots with the setting snapshotHostPath;
# while it is empty, Docker gets the container path, creates an empty
# root-owned directory on the host and the helper sees no data.
#
# The script reads the host side of the manager's bind mount from the running
# container, so it always matches the Compose override, and stores it in
# soda_scs_manager.settings:snapshotHostPath. It also pulls the helper image,
# which the Docker API does not pull by itself.
#
# Usage (once after the first start of the manager):
#   bash 01_scripts/scs-manager-stack/apply-snapshot-host-path.bash [--force]
# Without --force an existing value is kept.

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../global/scs-container-names.bash"

SNAPSHOT_CONTAINER_PATH="/var/scs-manager/snapshots"
HELPER_IMAGE="alpine:latest"
FORCE=0
if [ "${1:-}" = "--force" ]; then
  FORCE=1
elif [ $# -gt 0 ]; then
  echo "Unknown option: $1" >&2
  exit 2
fi

host_path="$(docker inspect "${SCS_CONTAINER_MANAGER}" \
  --format "{{range .Mounts}}{{if eq .Destination \"${SNAPSHOT_CONTAINER_PATH}\"}}{{.Source}}{{end}}{{end}}")"
if [ -z "${host_path}" ]; then
  echo "Error: ${SCS_CONTAINER_MANAGER} has no mount at ${SNAPSHOT_CONTAINER_PATH}." >&2
  exit 1
fi

current="$(docker exec "${SCS_CONTAINER_MANAGER}" drush config:get soda_scs_manager.settings snapshotHostPath --format=string 2>/dev/null || true)"
if [ -n "${current}" ] && [ "${FORCE}" -ne 1 ]; then
  echo "snapshotHostPath is already set (${current}); nothing to do (--force replaces it with ${host_path})."
else
  docker exec "${SCS_CONTAINER_MANAGER}" drush config:set soda_scs_manager.settings snapshotHostPath "${host_path}" -y >/dev/null
  echo "snapshotHostPath set to ${host_path}."
fi

echo "Pulling the helper image ${HELPER_IMAGE}..."
docker pull --quiet "${HELPER_IMAGE}" >/dev/null
echo "Done."
