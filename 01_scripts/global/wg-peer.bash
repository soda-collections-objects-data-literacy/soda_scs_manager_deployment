#!/usr/bin/env bash
# Manage the WireGuard peers of Prime's hub (wg0): one peer per person and
# device, keys generated here, handed over as a zip.
#
# Install on Prime, root-owned:
#   sudo install -o root -g root -m 755 \
#     /var/deploy/soda_scs_manager_deployment/01_scripts/global/wg-peer.bash \
#     /usr/local/sbin/scs-wg-peer
#
#   sudo scs-wg-peer add <name> [--user <login>] [--ip <address>] [--endpoint <host>]
#   sudo scs-wg-peer remove <name>
#   sudo scs-wg-peer list
#
# add: generates the key pair, picks the next free tunnel address, adds the
# peer live (no tunnel restart) and to wg0.conf, adds <login>@<subnet> to
# AllowUsers when that drop-in exists, and writes a zip (client config, QR
# code when qrencode is installed) to /root/wg-peers/. The zip holds the
# peer's private key: hand it over in person or through an end-to-end
# encrypted channel, then delete it. No copy of the private key stays in
# wg0.conf.
# Docs: docs/en/technical/maintenance/dev-to-prime.md, "Access through WireGuard".

set -euo pipefail

IFACE="${WG_PEER_IFACE:-wg0}"
WG_DIR="${WG_PEER_DIR:-/etc/wireguard}"
CONF="${WG_DIR}/${IFACE}.conf"
SERVER_PUB="${WG_DIR}/${IFACE}.pub"
OUT_DIR="${WG_PEER_OUT:-/root/wg-peers}"
SSHD_DROPIN="${WG_PEER_SSHD_DROPIN:-/etc/ssh/sshd_config.d/10-wireguard-only.conf}"
TAG="# scs-wg-peer:"

die() { echo "scs-wg-peer: $*" >&2; exit 2; }
usage() { sed -n '10,12p' "$0" | sed 's/^# \{0,1\}//'; }

[ "$(id -u)" -eq 0 ] || die "run as root (sudo)"
[ -f "$CONF" ] || die "$CONF not found"
command -v wg >/dev/null || die "wg not found (apt install wireguard-tools)"

# Hub address and prefix from the [Interface] Address line, e.g. 10.14.14.1/24.
hub_cidr="$(awk -F' *= *' '/^\[Interface\]/ { i = 1; next } /^\[/ { i = 0 } i && $1 == "Address" { print $2; exit }' "$CONF")"
[[ "$hub_cidr" =~ ^([0-9]+\.[0-9]+\.[0-9]+)\.([0-9]+)/24$ ]] || die "expected a /24 Address in [Interface] of $CONF, got '$hub_cidr'"
NET_PREFIX="${BASH_REMATCH[1]}"
HUB_HOST="${BASH_REMATCH[2]}"
SUBNET="${NET_PREFIX}.0/24"
LISTEN_PORT="$(awk -F' *= *' '$1 == "ListenPort" { print $2; exit }' "$CONF")"
LISTEN_PORT="${LISTEN_PORT:-51820}"

valid_name() { [[ "$1" =~ ^[a-z_][a-z0-9_.-]{0,31}$ ]]; }
valid_login() { [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9_.-]{0,31}$ ]]; } # Linux logins may hold capitals

# Peer blocks as "name<TAB>publickey<TAB>allowedips<TAB>login". Blocks this
# script wrote carry "# scs-wg-peer: <name> login=<login>"; for others the
# name is their first comment ("-" if none) and the login is empty.
peers() {
  awk -v tag="$TAG" '
    function flush() { if (inpeer) printf "%s\t%s\t%s\t%s\n", (name == "" ? "-" : name), pub, ips, login }
    /^\[Peer\]/ { flush(); inpeer = 1; name = ""; pub = ""; ips = ""; login = ""; next }
    /^\[/ { flush(); inpeer = 0; next }
    inpeer && index($0, tag) == 1 && name == "" {
      n = substr($0, length(tag) + 1); sub(/^ +/, "", n)
      split(n, f, " "); name = f[1]
      if (match(n, /login=[^ ]+/)) login = substr(n, RSTART + 6, RLENGTH - 6)
      next
    }
    inpeer && /^#/ && name == "" { n = $0; sub(/^# */, "", n); name = n; next }
    inpeer && /^PublicKey *=/ { sub(/^PublicKey *= */, ""); pub = $0; next }
    inpeer && /^AllowedIPs *=/ { sub(/^AllowedIPs *= */, ""); ips = $0; next }
    END { flush() }
  ' "$CONF"
}

used_hosts() {
  {
    peers | cut -f3 | tr ',' '\n'
    wg show "$IFACE" allowed-ips 2>/dev/null | cut -f2 | tr ' ' '\n'
  } | sed -n "s|^ *${NET_PREFIX//./\\.}\.\([0-9]*\)/32 *$|\1|p"
  echo "$HUB_HOST"
}

next_free_ip() {
  local used n
  used=" $(used_hosts | sort -un | tr '\n' ' ')"
  for n in $(seq 2 254); do
    [[ "$used" == *" $n "* ]] || { echo "${NET_PREFIX}.${n}"; return; }
  done
  die "no free address left in $SUBNET"
}

write_conf() { # atomic replace of wg0.conf, mode 600
  local tmp
  tmp="$(mktemp "${CONF}.XXXXXX")"
  cat >"$tmp"
  chmod 600 "$tmp"
  mv "$tmp" "$CONF"
}

allowusers_add() {
  local entry="$1@${SUBNET}"
  [ -f "$SSHD_DROPIN" ] || { echo "AllowUsers drop-in not set up yet; add '$entry' when you create it."; return; }
  if grep -Eq "^AllowUsers\b.*[[:space:]]${entry//./\\.}([[:space:]]|$)" "$SSHD_DROPIN"; then
    echo "AllowUsers already has $entry"
    return
  fi
  cp -p "$SSHD_DROPIN" "${SSHD_DROPIN}.bak"
  sed -i "s|^AllowUsers .*|& ${entry}|" "$SSHD_DROPIN"
  if sshd -t; then
    systemctl try-reload-or-restart ssh
    echo "AllowUsers: added $entry"
  else
    mv "${SSHD_DROPIN}.bak" "$SSHD_DROPIN"
    die "sshd -t failed, AllowUsers left unchanged"
  fi
}

allowusers_remove() {
  local entry="$1@${SUBNET}"
  [ -f "$SSHD_DROPIN" ] || return 0
  grep -q " ${entry}" "$SSHD_DROPIN" || return 0
  cp -p "$SSHD_DROPIN" "${SSHD_DROPIN}.bak"
  sed -i "/^AllowUsers /s| ${entry//./\\.}\b||" "$SSHD_DROPIN"
  if sshd -t; then
    systemctl try-reload-or-restart ssh
    echo "AllowUsers: removed $entry"
  else
    mv "${SSHD_DROPIN}.bak" "$SSHD_DROPIN"
    die "sshd -t failed, AllowUsers left unchanged"
  fi
}

host_fingerprint() {
  ssh-keygen -lf "${WG_PEER_HOSTKEY:-/etc/ssh/ssh_host_ed25519_key.pub}" 2>/dev/null | awk '{ print $2 }'
}

# Instructions for the person who gets the archive (German, short English part).
write_readme() {
  local file="$1" name="$2" ip="$3" login="$4" hub="${NET_PREFIX}.${HUB_HOST}" fp
  fp="$(host_fingerprint)"
  fp="${fp:-(beim Administrator erfragen / ask the administrator)}"
  cat >"$file" <<EOF
VPN-Zugang zu Prime (SODa SCS) – ${name}
=========================================

Dieses Archiv ist dein persönlicher Schlüssel zum internen Netz von Prime.
Gib es nicht weiter, leg es nicht in Cloud-Ordner und lösche es, sobald der
Tunnel eingerichtet ist. Ein Archiv gilt für genau ein Gerät.

Inhalt
  wg-prime.conf   Tunnel-Konfiguration (enthält deinen privaten Schlüssel)
  wg-prime.png    dieselbe Konfiguration als QR-Code (für Handy-Apps)

Deine Daten
  Tunnel-Adresse:  ${ip}
  Prime im Tunnel: ${hub}
  SSH-Login:       ${login}

1. WireGuard installieren und Tunnel importieren
   Windows, macOS: WireGuard von https://www.wireguard.com/install/ installieren,
     "Tunnel aus Datei importieren" -> wg-prime.conf -> "Aktivieren".
   Android, iOS: WireGuard-App aus dem Store, "+" -> "QR-Code scannen" -> wg-prime.png.
   Linux (Debian/Ubuntu):
     sudo apt install wireguard
     sudo install -m 600 wg-prime.conf /etc/wireguard/wg-prime.conf
     sudo systemctl enable --now wg-quick@wg-prime     # startet auch nach jedem Neustart

   Nur Verbindungen zu Prime laufen durch den Tunnel; dein übriger
   Internetverkehr bleibt, wie er ist.

2. Testen
     ping ${hub}
     ssh ${login}@${hub}
   Beim ersten Verbinden fragt SSH nach dem Host-Schlüssel. Er muss so lauten:
     ED25519 ${fp}
   Stimmt er nicht, brich ab ("no") und melde dich beim Administrator.

3. SSH-Konfiguration anpassen (optional, empfohlen)
   In ~/.ssh/config (Windows: C:\\Users\\<Name>\\.ssh\\config):
     Host prime
       HostName ${hub}
       User ${login}
   Danach reicht: ssh prime
   Ab jetzt nimmt Prime SSH nur noch durch den Tunnel an; die öffentliche
   Adresse funktioniert für SSH nicht mehr. Webseiten (https) sind davon
   nicht betroffen.

4. Archiv löschen
   Wenn der Tunnel läuft: dieses Archiv und die entpackten Dateien löschen
   (auch aus Downloads, Messenger-Anhängen und dem Papierkorb). Die App bzw.
   /etc/wireguard hat die Konfiguration gespeichert.

Wenn etwas nicht geht
  - Tunnel aktiv? (App zeigt "Aktiv"; Linux: sudo wg show -> "latest handshake")
  - Kein Handshake: Manche Firmen- oder Hotel-Netze sperren UDP-Port 51820.
    Probier ein anderes Netz (z. B. Handy-Hotspot) und sag dem Administrator Bescheid.
  - "Permission denied": dein SSH-Schlüssel ist für diese Tunnel-Adresse
    noch nicht freigeschaltet – Administrator fragen.

Gerät verloren, gestohlen oder neu aufgesetzt?
  Sofort dem Administrator melden. Er sperrt den Zugang (scs-wg-peer remove
  ${name}) und stellt bei Bedarf ein neues Archiv aus.

-------------------------------------------------------------------------------
English, short
  1. Install WireGuard (https://www.wireguard.com/install/), import wg-prime.conf
     (phone: scan wg-prime.png), activate the tunnel. Linux: see the commands above.
  2. Test: ping ${hub}, then ssh ${login}@${hub}.
     The host key must read: ED25519 ${fp}
  3. Optional ~/.ssh/config: Host prime / HostName ${hub} / User ${login}.
     SSH to Prime works only through the tunnel from now on.
  4. Delete this archive once the tunnel works. It is your private key: never
     share it. Lost or reinstalled device: tell the administrator right away.
EOF
}

default_endpoint() {
  ip -4 route get 1.1.1.1 2>/dev/null | awk '{ for (i = 1; i < NF; i++) if ($i == "src") { print $(i + 1); exit } }'
}

cmd_add() {
  local name="" login="" ip="" endpoint=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --user) login="${2:?}"; shift 2 ;;
      --ip) ip="${2:?}"; shift 2 ;;
      --endpoint) endpoint="${2:?}"; shift 2 ;;
      -*) die "unknown option $1" ;;
      *) [ -z "$name" ] || die "one name only"; name="$1"; shift ;;
    esac
  done
  valid_name "$name" || die "name: lowercase letters, digits, . _ - (e.g. kamann or rnsrk-laptop)"
  login="${login:-$name}"
  valid_login "$login" || die "invalid --user"
  getent passwd "$login" >/dev/null || die "no account '$login' on this host (use --user <login> for a second device)"
  peers | cut -f1 | grep -x "$name" >/dev/null && die "peer '$name' exists; remove it first"

  if [ -n "$ip" ]; then
    [[ "$ip" =~ ^${NET_PREFIX//./\\.}\.([0-9]+)$ ]] && [ "${BASH_REMATCH[1]}" -ge 2 ] && [ "${BASH_REMATCH[1]}" -le 254 ] \
      || die "--ip must be inside $SUBNET"
    used_hosts | grep -x "${BASH_REMATCH[1]}" >/dev/null && die "$ip is taken"
  else
    ip="$(next_free_ip)"
  fi
  endpoint="${endpoint:-$(default_endpoint)}"
  [ -n "$endpoint" ] || die "cannot find the public address; pass --endpoint <host>"
  [ -r "$SERVER_PUB" ] || die "$SERVER_PUB not found"

  local priv pub psk
  umask 077
  WORK="$(mktemp -d)"
  trap 'rm -rf "$WORK"' EXIT
  local work="$WORK"
  priv="$(wg genkey)"
  pub="$(wg pubkey <<<"$priv")"
  psk="$(wg genpsk)"

  printf '%s\n' "$psk" >"$work/psk"
  wg set "$IFACE" peer "$pub" preshared-key "$work/psk" allowed-ips "${ip}/32"

  { cat "$CONF"; printf '\n[Peer]\n%s %s login=%s\nPublicKey = %s\nPresharedKey = %s\nAllowedIPs = %s/32\n' \
      "$TAG" "$name" "$login" "$pub" "$psk" "$ip"; } | write_conf

  mkdir -p "$work/$name"
  cat >"$work/$name/wg-prime.conf" <<EOF
# WireGuard access to Prime for ${name} (${ip}).
# Linux: sudo install -m 600 wg-prime.conf /etc/wireguard/ && sudo systemctl enable --now wg-quick@wg-prime
# Windows/macOS/Android/iOS: WireGuard app, "Import tunnel from file" (or scan wg-prime.png).
# Then: ssh ${login}@${NET_PREFIX}.${HUB_HOST}
# Keep this file private: it is your key to Prime's network.

[Interface]
Address = ${ip}/32
PrivateKey = ${priv}

[Peer]
PublicKey = $(cat "$SERVER_PUB")
PresharedKey = ${psk}
Endpoint = ${endpoint}:${LISTEN_PORT}
AllowedIPs = ${SUBNET}
PersistentKeepalive = 25
EOF
  if command -v qrencode >/dev/null; then
    qrencode -o "$work/$name/wg-prime.png" <"$work/$name/wg-prime.conf"
  else
    echo "qrencode not installed: no QR code (apt install qrencode)"
  fi
  write_readme "$work/$name/LIESMICH-README.txt" "$name" "$ip" "$login"

  mkdir -p "$OUT_DIR"
  chmod 700 "$OUT_DIR"
  local zip
  zip="${OUT_DIR}/${name}-$(date +%Y%m%d-%H%M%S).zip"
  if command -v zip >/dev/null; then
    (cd "$work" && zip -qr "$zip" "$name")
  else
    zip="${zip%.zip}.tar.gz"
    tar -C "$work" -czf "$zip" "$name"
  fi
  chmod 600 "$zip"

  allowusers_add "$login"

  cat <<EOF

Peer '${name}' added: ${ip}, login ${login}.
Archive: ${zip}
  Hand it over in person or end-to-end encrypted, then: rm ${zip}
Still to do by hand, in ~${login}/.ssh/authorized_keys:
  from="${ip}" in front of each key used from this device
  (several devices: from="${ip},<other address>")
EOF
}

cmd_remove() {
  local name="${1:-}" pub login
  valid_name "$name" || die "usage: scs-wg-peer remove <name>"
  pub="$(peers | awk -F'\t' -v n="$name" '$1 == n { print $2; exit }')"
  login="$(peers | awk -F'\t' -v n="$name" '$1 == n { print $4; exit }')"
  [ -n "$pub" ] || die "no peer '$name' in $CONF"
  wg set "$IFACE" peer "$pub" remove
  awk -v n="$name" -v tag="$TAG" '
    function flush() { if (block != "" && !drop) printf "%s", block; block = ""; drop = 0 }
    /^\[Peer\]/ { flush(); block = $0 "\n"; inpeer = 1; next }
    /^\[/ { flush(); inpeer = 0; print; next }
    inpeer {
      block = block $0 "\n"
      if (index($0, tag) == 1) { c = substr($0, length(tag) + 1); sub(/^ +/, "", c); split(c, f, " "); c = f[1] }
      else { c = $0; sub(/^# */, "", c) }
      if ($0 ~ /^#/ && c == n) drop = 1
      next
    }
    { print }
    END { flush() }
  ' "$CONF" | write_conf
  echo "Peer '$name' removed (live and from $CONF)."
  if [ -z "$login" ]; then
    echo "AllowUsers unchanged (peer was not created by scs-wg-peer, login unknown)."
  elif peers | cut -f4 | grep -x "$login" >/dev/null; then
    echo "AllowUsers unchanged ($login has other peers)."
  else
    allowusers_remove "$login"
  fi
  echo "Remove the matching from= address in that account's authorized_keys."
}

cmd_list() {
  local hs now
  now="$(date +%s)"
  hs="$(wg show "$IFACE" latest-handshakes 2>/dev/null || true)"
  printf '%-20s %-16s %-14s %s\n' NAME ADDRESS LOGIN "LAST HANDSHAKE"
  peers | while IFS=$'\t' read -r name pub ips login; do
    local t ago
    t="$(awk -v p="$pub" '$1 == p { print $2 }' <<<"$hs")"
    if [ -z "$t" ] || [ "$t" = 0 ]; then ago="never"; else ago="$(( (now - t) / 60 )) min ago"; fi
    printf '%-20s %-16s %-14s %s\n' "$name" "${ips%/32}" "${login:--}" "$ago"
  done
}

case "${1:-}" in
  add) shift; cmd_add "$@" ;;
  remove) shift; cmd_remove "$@" ;;
  list) cmd_list ;;
  -h|--help|help|"") usage ;;
  *) die "unknown command '$1'" ;;
esac
