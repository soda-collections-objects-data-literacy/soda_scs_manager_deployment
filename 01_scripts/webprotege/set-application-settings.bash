#!/bin/bash

# Set WebProtégé's own address and system notification address.
#
# WebProtégé builds e-mail links and permalinks from its application settings
# (MongoDB, collection ApplicationPreferences, document "Preferences") and shows
# the banner "WebProtégé is not configured properly" while the host or the
# notification address is empty. Nothing else sets them on a new install.
#
# Sets:
#   applicationLocation             https://${WEBPROTEGE_WEBPROTEGE_DOMAIN} (port 443, empty path)
#   systemNotificationEmailAddress  ${WEBPROTEGE_SYSTEM_NOTIFICATION_EMAIL}; when that key is
#                                   empty, ${SCS_PLATFORM_ADMIN_EMAIL}, but only into an empty
#                                   field, so an address set in WebProtégé's admin UI stays.
# Application name and upload limit stay as they are.
#
# WebProtégé reads the settings once and keeps them in memory, so the script
# recreates the WebProtégé container when it changed something. Nothing changes
# on a second run.
#
# Usage:
#   01_scripts/webprotege/set-application-settings.bash [--no-restart]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"

# Loads the root .env and the container names.
# shellcheck source=/dev/null
source "${SCRIPT_DIR}/../global/scs-container-names.bash"

RESTART=1
while [ $# -gt 0 ]; do
  case "$1" in
    --no-restart) RESTART=0; shift ;;
    -h|--help) sed -n '3,22p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

HOST="${WEBPROTEGE_WEBPROTEGE_DOMAIN:-}"
EMAIL="${WEBPROTEGE_SYSTEM_NOTIFICATION_EMAIL:-}"
OVERWRITE_EMAIL=true
if [ -z "${EMAIL}" ]; then
  EMAIL="${SCS_PLATFORM_ADMIN_EMAIL:-}"
  OVERWRITE_EMAIL=false
fi

# Both values end up in a string of a mongo shell script: refuse quotes,
# backslashes, whitespace and control characters, so nothing can break out of it.
HOST_PATTERN='^[A-Za-z0-9.-]+$'
EMAIL_PATTERN='^[^"\\[:space:][:cntrl:]@]+@[^"\\[:space:][:cntrl:]@]+$'
if ! [[ "${HOST}" =~ ${HOST_PATTERN} ]]; then
  echo "Error: WEBPROTEGE_WEBPROTEGE_DOMAIN is empty or not a host name: '${HOST}'." >&2
  exit 1
fi
if ! [[ "${EMAIL}" =~ ${EMAIL_PATTERN} ]]; then
  echo "Error: set WEBPROTEGE_SYSTEM_NOTIFICATION_EMAIL or SCS_PLATFORM_ADMIN_EMAIL in .env to an e-mail address." >&2
  exit 1
fi

MONGO_SHELL="mongo"
if docker exec "${SCS_CONTAINER_WEBPROTEGE_MONGODB}" sh -c 'command -v mongosh' >/dev/null 2>&1; then
  MONGO_SHELL="mongosh"
fi

# Prints one line: "unchanged", "created", or "updated" followed by the changed fields.
read -r -d '' MONGO_SCRIPT <<JS || true
var host = "${HOST}";
var email = "${EMAIL}";
var overwriteEmail = ${OVERWRITE_EMAIL};
var location = { scheme: "https", host: host, path: "", port: NumberInt(443) };
var prefs = db.ApplicationPreferences.findOne({ _id: "Preferences" });
if (prefs === null) {
  // WebProtégé writes its defaults on the first read; same document, our values.
  db.ApplicationPreferences.insertOne({
    _id: "Preferences",
    applicationName: "WebProtégé",
    systemNotificationEmailAddress: email,
    applicationLocation: location,
    maxUploadSize: NumberLong("9223372036854775807")
  });
  print("created");
} else {
  var current = prefs.applicationLocation || {};
  var changes = {};
  if (current.scheme !== location.scheme || current.host !== location.host
      || current.path !== location.path || Number(current.port) !== 443) {
    changes.applicationLocation = location;
  }
  var currentEmail = prefs.systemNotificationEmailAddress || "";
  if (currentEmail !== email && (overwriteEmail || currentEmail === "")) {
    changes.systemNotificationEmailAddress = email;
  }
  if (Object.keys(changes).length === 0) {
    print("unchanged");
  } else {
    db.ApplicationPreferences.updateOne({ _id: "Preferences" }, { \$set: changes });
    print("updated " + Object.keys(changes).join(" "));
  }
}
JS

result="$(docker exec "${SCS_CONTAINER_WEBPROTEGE_MONGODB}" "${MONGO_SHELL}" --quiet webprotege --eval "${MONGO_SCRIPT}" | tail -n 1)"

case "${result}" in
  unchanged)
    echo "WebProtégé application settings already set (host ${HOST}); nothing to do."
    exit 0
    ;;
  created)
    echo "WebProtégé application settings created: host ${HOST} and the notification address."
    ;;
  updated\ *)
    echo "WebProtégé application settings updated: ${result#updated }."
    ;;
  *)
    echo "Error: unexpected answer from MongoDB: ${result}" >&2
    exit 1
    ;;
esac

if [ "${RESTART}" -eq 1 ]; then
  echo "Recreating ${SCS_CONTAINER_WEBPROTEGE}, which keeps the old settings in memory"
  cd "${ROOT_DIR}"
  docker compose up -d --no-deps --force-recreate "${SCS_CONTAINER_WEBPROTEGE}"
else
  echo "Recreate ${SCS_CONTAINER_WEBPROTEGE} so WebProtégé reads the new settings:"
  echo "  docker compose up -d --no-deps --force-recreate ${SCS_CONTAINER_WEBPROTEGE}"
fi
echo "Done."
