#!/bin/bash

# Local development profile: create a local CA and a wildcard certificate for
# the SCS domain, plus the files the profile mounts
# (00_custom_configs/local-tls/docker/docker-compose.local-tls.yml).
#
# Usage:
#   bash 01_scripts/global/local-tls.bash [--extra-san '*.my-wisski.scs.test']...
#
# Keeps the CA in local-tls-ca/ (git-ignored, never mounted; override with
# SCS_LOCAL_TLS_CA_DIR):
#   ca.key, ca.crt            local CA, created once and kept on later runs;
#                             it may sign names under the SCS domain only
#
# Writes into local-tls/ (git-ignored; override with SCS_LOCAL_TLS_DIR), which
# the profile mounts into Traefik and other containers:
#   ca.crt                    copy of the CA certificate
#   <domain>.key, <domain>.crt wildcard certificate, issued again on every run
#   tls.yml                   Traefik file provider: default certificate
#   ca-bundle.crt             this host's CA bundle plus the local CA
#   webprotege-cacerts        Java truststore of the WebProtégé image plus the local CA
#
# The domain is ${SCS_SUBDOMAIN}.${SCS_BASE_DOMAIN} from .env. *.localhost does
# not work (curl resolves it to loopback); use e.g. SCS_BASE_DOMAIN=test.
# Every WissKI instance needs its own --extra-san '*.<instance>.<domain>',
# because a wildcard covers one level only (raw.<instance>.<domain>).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
TLS_DIR="${SCS_LOCAL_TLS_DIR:-${ROOT_DIR}/local-tls}"
CA_DIR="${SCS_LOCAL_TLS_CA_DIR:-${ROOT_DIR}/local-tls-ca}"
CA_DAYS=3650
# Browsers reject leaf certificates valid for more than 825 days.
CERT_DAYS=825
# Debian/Ubuntu path; Fedora/RHEL use /etc/pki/tls/certs/ca-bundle.crt.
SYSTEM_CA_BUNDLE="${SCS_SYSTEM_CA_BUNDLE:-/etc/ssl/certs/ca-certificates.crt}"
JAVA_CACERTS="/docker-java-home/lib/security/cacerts"
JAVA_CACERTS_PASSWORD="changeit"
WEBPROTEGE_IMAGE="webprotege:scs"

extra_sans=()
while [ $# -gt 0 ]; do
  case "$1" in
    --extra-san) extra_sans+=("${2:?--extra-san needs a DNS name}"); shift 2 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

if [ -f "${ROOT_DIR}/.env" ]; then
  set -a
  # shellcheck source=/dev/null
  source "${ROOT_DIR}/.env"
  set +a
fi
: "${SCS_SUBDOMAIN:?SCS_SUBDOMAIN is not set (.env)}"
: "${SCS_BASE_DOMAIN:?SCS_BASE_DOMAIN is not set (.env)}"
DOMAIN="${SCS_SUBDOMAIN}.${SCS_BASE_DOMAIN}"
if [[ "${SCS_BASE_DOMAIN}" == "localhost" || "${SCS_BASE_DOMAIN}" == *.localhost ]]; then
  echo "Error: ${DOMAIN} is under .localhost; curl and PHP resolve it to loopback. Use e.g. SCS_BASE_DOMAIN=test." >&2
  exit 1
fi

if [ ! -r "${SYSTEM_CA_BUNDLE}" ]; then
  echo "Error: no system CA bundle at ${SYSTEM_CA_BUNDLE}. Set SCS_SYSTEM_CA_BUNDLE to this host's bundle (e.g. /etc/pki/tls/certs/ca-bundle.crt)." >&2
  exit 1
fi
for san in "${extra_sans[@]}"; do
  if [[ "${san}" != *".${DOMAIN}" ]]; then
    echo "Error: --extra-san ${san} is not under ${DOMAIN}; the local CA may sign only names under it." >&2
    exit 2
  fi
done

mkdir -p "${TLS_DIR}" "${CA_DIR}"
chmod 700 "${CA_DIR}"
# Earlier versions kept the CA key next to the files Traefik mounts.
if [ -f "${TLS_DIR}/ca.key" ] && [ ! -f "${CA_DIR}/ca.key" ]; then
  echo "Moving the CA key out of the mounted directory to ${CA_DIR}."
  mv "${TLS_DIR}/ca.key" "${CA_DIR}/ca.key"
  cp "${TLS_DIR}/ca.crt" "${CA_DIR}/ca.crt"
fi
cd "${CA_DIR}"

if [ -f ca.key ] && [ -f ca.crt ]; then
  echo "Keeping the existing local CA (${CA_DIR}/ca.crt)."
  new_ca_hint="delete ${CA_DIR} and ${TLS_DIR}/ca.crt, run again and trust the new ca.crt"
  permitted="$(openssl x509 -in ca.crt -noout -ext nameConstraints 2>/dev/null | grep -o 'DNS:[^,[:space:]]*' || true)"
  if [ -z "${permitted}" ]; then
    echo "Warning: this CA may sign any domain. For one limited to ${DOMAIN}, ${new_ca_hint}." >&2
  elif ! grep -qx "DNS:${DOMAIN}" <<<"${permitted}"; then
    echo "Error: this CA may sign only ${permitted//$'\n'/, }, not ${DOMAIN} (SCS_SUBDOMAIN or SCS_BASE_DOMAIN changed?). For ${DOMAIN}, ${new_ca_hint}." >&2
    exit 1
  fi
elif [ -f "${TLS_DIR}/ca.crt" ]; then
  echo "Error: ${TLS_DIR}/ca.crt exists but its key is not in ${CA_DIR}. Put ca.key and ca.crt there, or delete ${TLS_DIR}/ca.crt to create a new CA (browsers must trust it again)." >&2
  exit 1
else
  echo "Creating the local CA in ${CA_DIR} (names under ${DOMAIN} only)..."
  openssl req -x509 -new -nodes -newkey rsa:4096 -sha256 -days "${CA_DAYS}" \
    -keyout ca.key -out ca.crt -subj "/CN=SCS local development CA (${DOMAIN})" \
    -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" \
    -addext "nameConstraints=critical,permitted;DNS:${DOMAIN}"
  chmod 600 ca.key
fi
cp ca.crt "${TLS_DIR}/ca.crt"
cd "${TLS_DIR}"

sans="DNS:${DOMAIN},DNS:*.${DOMAIN},DNS:*.manager.${DOMAIN}"
for san in "${extra_sans[@]}"; do
  sans="${sans},DNS:${san}"
done
echo "Issuing the certificate for ${sans}..."
openssl req -new -nodes -newkey rsa:2048 -keyout "${DOMAIN}.key" -out "${DOMAIN}.csr" -subj "/CN=*.${DOMAIN}"
openssl x509 -req -in "${DOMAIN}.csr" -CA "${CA_DIR}/ca.crt" -CAkey "${CA_DIR}/ca.key" -CAcreateserial -CAserial "${CA_DIR}/ca.srl" -sha256 -days "${CERT_DAYS}" \
  -out "${DOMAIN}.crt" \
  -extfile <(printf 'subjectAltName=%s\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n' "${sans}")
rm -f "${DOMAIN}.csr"
chmod 600 "${DOMAIN}.key"

cat > tls.yml <<EOF
tls:
  stores:
    default:
      defaultCertificate:
        certFile: /etc/traefik/dynamic/${DOMAIN}.crt
        keyFile: /etc/traefik/dynamic/${DOMAIN}.key
EOF

cat "${SYSTEM_CA_BUNDLE}" ca.crt > ca-bundle.crt

if docker image inspect "${WEBPROTEGE_IMAGE}" >/dev/null 2>&1; then
  echo "Building the WebProtégé Java truststore..."
  docker run --rm --user "$(id -u):$(id -g)" -v "${TLS_DIR}:/out" --entrypoint sh "${WEBPROTEGE_IMAGE}" -c "
    cp ${JAVA_CACERTS} /out/webprotege-cacerts.new &&
    chmod 644 /out/webprotege-cacerts.new &&
    keytool -importcert -noprompt -alias scs-local-ca -file /out/ca.crt \
      -keystore /out/webprotege-cacerts.new -storepass ${JAVA_CACERTS_PASSWORD} >/dev/null"
  mv webprotege-cacerts.new webprotege-cacerts
else
  echo "Warning: image ${WEBPROTEGE_IMAGE} not built yet; run this script again after 'docker compose build' for webprotege-cacerts." >&2
fi

cat <<EOF

Done. Next steps:
1. Append 00_custom_configs/local-tls/docker/docker-compose.local-tls.yml to COMPOSE_FILE in .env (last).
2. Trust ${TLS_DIR}/ca.crt in your browser or OS. Keep ${CA_DIR} on this machine.
3. Name resolution on the machine with the browser, e.g. /etc/hosts:
   <host IP> ${DOMAIN} manager.${DOMAIN} auth.${DOMAIN} drive.${DOMAIN} office.${DOMAIN} webprotege.${DOMAIN} dbms.${DOMAIN} docs.${DOMAIN} health.${DOMAIN}
   WissKI instances need <instance>.${DOMAIN} and raw.<instance>.${DOMAIN} as well, on the host
   itself too (wildcard DNS such as dnsmasq avoids one line per instance).
4. docker compose up -d
EOF
