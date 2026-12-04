#!/usr/bin/env bash
# Read-only check of SSH access to Prime through WireGuard and of the host firewall.
#
#   sudo bash 01_scripts/global/prime-access-check.bash [--subnet CIDR] [--iface NAME] [--port N] [--user NAME]
#
# Changes nothing. Without root it checks what it can and reports the rest as
# SKIP. Exit code 1 when a check fails.
# Docs: docs/en/technical/maintenance/dev-to-prime.md, "Access through WireGuard".

set -uo pipefail

SUBNET="10.14.14.0/24"
IFACE="wg0"
WG_PORT="51820"
ACCOUNT="${SUDO_USER:-$(id -un)}"

usage() { sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
  case "$1" in
    --subnet) SUBNET="${2:?}"; shift 2 ;;
    --iface) IFACE="${2:?}"; shift 2 ;;
    --port) WG_PORT="${2:?}"; shift 2 ;;
    --user) ACCOUNT="${2:?}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

FAILED=0
ok()   { printf 'OK    %s\n' "$*"; }
warn() { printf 'WARN  %s\n' "$*"; }
fail() { printf 'FAIL  %s\n' "$*"; FAILED=1; }
skip() { printf 'SKIP  %s\n' "$*"; }
section() { printf '\n== %s\n' "$*"; }

IS_ROOT=0
[ "$(id -u)" -eq 0 ] && IS_ROOT=1

# --- IPv4 helpers --------------------------------------------------------------

ip_to_int() {
  local IFS=. a b c d
  read -r a b c d <<<"$1"
  echo $(( (a << 24) | (b << 16) | (c << 8) | d ))
}

is_ipv4() { [[ "$1" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; }

# True when $1 (address or CIDR) lies inside $SUBNET.
in_subnet() {
  local addr="${1%/*}" bits=32 net_bits="${SUBNET#*/}" net mask
  [[ "$1" == */* ]] && bits="${1#*/}"
  is_ipv4 "$addr" || return 1
  [ "$bits" -ge "$net_bits" ] || return 1
  net=$(ip_to_int "${SUBNET%/*}")
  mask=$(( net_bits == 0 ? 0 : (0xFFFFFFFF << (32 - net_bits)) & 0xFFFFFFFF ))
  [ $(( $(ip_to_int "$addr") & mask )) -eq $(( net & mask )) ]
}

if ! is_ipv4 "${SUBNET%/*}" || [[ "$SUBNET" != */* ]]; then
  echo "--subnet must be an IPv4 CIDR, got: $SUBNET" >&2
  exit 2
fi

# --- sshd ----------------------------------------------------------------------

section "sshd"
SSHD="$(command -v sshd || echo /usr/sbin/sshd)"
if [ ! -x "$SSHD" ]; then
  fail "sshd is not installed"
elif [ "$IS_ROOT" -eq 0 ]; then
  skip "sshd settings (needs root: sshd -T)"
else
  sshd_conf="$("$SSHD" -T 2>/dev/null)"
  if [ -z "$sshd_conf" ]; then
    fail "sshd -T failed: the configuration does not parse (sshd -t shows why)"
  else
    listen="$(awk '$1 == "listenaddress" { print $2 }' <<<"$sshd_conf")"
    if grep -Eq '^(0\.0\.0\.0|\[::\]):' <<<"$listen"; then
      ok "sshd listens on all addresses (AllowUsers restricts the logins)"
    else
      fail "sshd listens only on: $(tr '\n' ' ' <<<"$listen")- it will not start when that address is missing at boot"
    fi
    for pair in "passwordauthentication no" "kbdinteractiveauthentication no"; do
      if grep -qx "$pair" <<<"$sshd_conf"; then ok "sshd: $pair"; else fail "sshd: expected '$pair'"; fi
    done
    allow_users="$(awk '$1 == "allowusers" { print $2 }' <<<"$sshd_conf")"
    if [ -z "$allow_users" ]; then
      fail "sshd: no AllowUsers, logins are accepted from every address SSH reaches"
    else
      while IFS= read -r entry || [ -n "$entry" ]; do
        if [[ "$entry" == *@* ]] && in_subnet "${entry#*@}"; then
          ok "sshd: AllowUsers $entry"
        else
          fail "sshd: AllowUsers $entry is not limited to $SUBNET"
        fi
      done <<<"$allow_users"
    fi
    root_login="$(awk '$1 == "permitrootlogin" { print $2 }' <<<"$sshd_conf")"
    case "$root_login" in
      no|prohibit-password|without-password) ok "sshd: permitrootlogin $root_login" ;;
      *) fail "sshd: permitrootlogin $root_login (expected no or prohibit-password)" ;;
    esac
    key_files="$(awk '$1 == "authorizedkeysfile" { $1 = ""; sub(/^ /, ""); print }' <<<"$sshd_conf")"
    if [ "$key_files" = ".ssh/authorized_keys" ]; then
      ok "sshd: keys only from .ssh/authorized_keys"
    else
      fail "sshd: authorizedkeysfile '$key_files' (expected only .ssh/authorized_keys, the file checked below)"
    fi
  fi
fi

ssh_unit_enabled=0
for unit in ssh.service sshd.service ssh.socket; do
  if [ "$(systemctl is-enabled "$unit" 2>/dev/null)" = "enabled" ]; then
    ok "$unit is enabled (starts at boot)"
    ssh_unit_enabled=1
    break
  fi
done
[ "$ssh_unit_enabled" -eq 1 ] || fail "no enabled ssh unit (ssh.service, sshd.service or ssh.socket)"

# --- WireGuard -----------------------------------------------------------------

section "WireGuard ($IFACE)"
WG_UNIT="wg-quick@${IFACE}.service"

if modinfo wireguard >/dev/null 2>&1 || [ -d /sys/module/wireguard ]; then
  ok "kernel module wireguard available"
else
  fail "kernel module wireguard not found"
fi

if command -v wg >/dev/null 2>&1; then
  ok "wg tools installed"
else
  fail "wg tools missing (apt install wireguard-tools)"
fi

state="$(systemctl is-enabled "$WG_UNIT" 2>/dev/null)"
if [ "$state" = "enabled" ]; then
  ok "$WG_UNIT is enabled (starts at boot)"
else
  fail "$WG_UNIT is not enabled (${state:-unknown})"
fi

state="$(systemctl is-active "$WG_UNIT" 2>/dev/null)"
if [ "$state" = "active" ]; then
  ok "$WG_UNIT is active"
else
  fail "$WG_UNIT is not active (${state:-unknown})"
fi

if [ "$(systemctl show "$WG_UNIT" -p LoadState --value 2>/dev/null)" != "loaded" ]; then
  skip "Docker dependency of $WG_UNIT (unit not installed)"
elif deps="$(systemctl show "$WG_UNIT" -p Requires -p Requisite -p BindsTo -p PartOf -p After -p Wants 2>/dev/null)" && grep -qi docker <<<"$deps"; then
  fail "$WG_UNIT depends on Docker: $(grep -i docker <<<"$deps" | tr '\n' ' ')"
else
  ok "$WG_UNIT does not depend on Docker"
fi

if [ -f "/etc/wireguard/${IFACE}.conf" ] || [ "$IS_ROOT" -eq 1 ]; then
  conf="/etc/wireguard/${IFACE}.conf"
  if [ ! -e "$conf" ]; then
    fail "$conf is missing"
  else
    mode="$(stat -c '%a %U' "$conf")"
    if [ "$mode" = "600 root" ]; then
      ok "$conf is mode 600, owned by root"
    else
      fail "$conf is '$mode', expected '600 root'"
    fi
    if [ "$IS_ROOT" -eq 1 ] && grep -Eq '^[[:space:]]*PrivateKey[[:space:]]*=' "$conf"; then
      warn "$conf holds the private key inline; the example keeps it in a separate file"
    fi
  fi
else
  skip "/etc/wireguard/${IFACE}.conf (needs root to read /etc/wireguard)"
fi

addr="$(ip -4 -o addr show dev "$IFACE" 2>/dev/null | awk '{ print $4 }' | head -n1)"
if [ -z "$addr" ]; then
  fail "$IFACE has no IPv4 address (interface down?)"
elif in_subnet "${addr%/*}"; then
  ok "$IFACE has $addr, inside $SUBNET"
else
  fail "$IFACE has $addr, outside $SUBNET"
fi

if [ "$IS_ROOT" -eq 1 ]; then
  port="$(wg show "$IFACE" listen-port 2>/dev/null)"
  if [ "$port" = "$WG_PORT" ]; then
    ok "$IFACE listens on UDP $WG_PORT"
  else
    fail "$IFACE listens on '${port:-nothing}', expected $WG_PORT"
  fi
  peers="$(wg show "$IFACE" peers 2>/dev/null | wc -l)"
  if [ "$peers" -gt 0 ]; then
    ok "$IFACE has $peers peer(s)"
  else
    warn "$IFACE has no peers"
  fi
else
  skip "wg show (needs root)"
fi

# Unit that loads an nftables table at boot: enabled, and not tied to Docker.
check_boot_unit() {
  local unit="$1" when_off="$2" state deps
  state="$(systemctl is-enabled "$unit" 2>/dev/null)"
  if [ "$state" = "enabled" ]; then
    ok "$unit is enabled (loads at boot)"
  else
    fail "$unit is not enabled (${state:-unknown}): $when_off"
  fi
  if [ "$(systemctl show "$unit" -p LoadState --value 2>/dev/null)" != "loaded" ]; then
    skip "Docker dependency of $unit (unit not installed)"
  elif deps="$(systemctl show "$unit" -p Requires -p Requisite -p BindsTo -p PartOf -p After -p Wants 2>/dev/null)" && grep -qi docker <<<"$deps"; then
    fail "$unit depends on Docker: $(grep -i docker <<<"$deps" | tr '\n' ' ')"
  else
    ok "$unit does not depend on Docker"
  fi
}

# --- SSH guard -----------------------------------------------------------------

section "SSH guard (port 22 only on $IFACE)"
check_boot_unit ssh-wireguard-only.service "port 22 is open from outside"
if [ "$IS_ROOT" -eq 0 ]; then
  skip "nftables table ssh_wireguard_only (needs root: nft list table)"
elif ! table="$(nft list table inet ssh_wireguard_only 2>/dev/null)"; then
  fail "nftables table inet ssh_wireguard_only is not loaded"
elif grep -q "\"${IFACE}\"" <<<"$table" && grep -Eq 'tcp dport 22 drop' <<<"$table"; then
  ok "port 22 is dropped except on $IFACE and lo"
else
  fail "table ssh_wireguard_only does not allow 22 on $IFACE and drop the rest"
fi

# --- Host firewall -------------------------------------------------------------

section "Host firewall (table host_firewall)"
check_boot_unit host-firewall.service "the host has no firewall"
if [ "$IS_ROOT" -eq 0 ]; then
  skip "nftables table host_firewall (needs root: nft list table)"
elif ! table="$(nft list table inet host_firewall 2>/dev/null)"; then
  fail "nftables table inet host_firewall is not loaded"
else
  if grep -q 'hook input .*policy drop' <<<"$table"; then
    ok "input: default drop"
  else
    fail "input chain of host_firewall does not drop by default"
  fi
  # The way in: WireGuard from outside, then everything on the tunnel (sshd).
  for rule in "udp dport $WG_PORT accept" "iifname \"$IFACE\" accept" "tcp dport 22 accept"; do
    if grep -qF "$rule" <<<"$table"; then
      ok "input keeps the way in: $rule"
    else
      fail "input lacks '$rule': the firewall would lock out SSH through the tunnel"
    fi
  done
  if grep -q 'ct status dnat drop' <<<"$table"; then
    ok "forward: published container ports from outside only on $(grep -A3 'set public_tcp' <<<"$table" | sed -n 's/.*elements = { \(.*\) }/\1/p')"
  else
    fail "forward chain of host_firewall does not drop other published ports"
  fi
fi

# --- authorized_keys -----------------------------------------------------------

section "authorized_keys of $ACCOUNT"
home="$(getent passwd "$ACCOUNT" | cut -d: -f6)"
keys="${home}/.ssh/authorized_keys"
if [ -z "$home" ]; then
  fail "user $ACCOUNT not found"
elif [ ! -r "$keys" ]; then
  skip "$keys is not readable (missing, or run with sudo)"
else
  count=0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    count=$((count + 1))
    label="$(awk '{ print $NF }' <<<"$line")"
    from="$(grep -o 'from="[^"]*"' <<<"$line" | head -n1 | sed 's/^from="//; s/"$//')"
    if [ -z "$from" ]; then
      fail "key '$label' has no from= (accepted from any address SSH reaches)"
      continue
    fi
    outside=""
    IFS=',' read -ra patterns <<<"$from"
    for pattern in "${patterns[@]}"; do
      case "$pattern" in '!'*) continue ;; esac
      in_subnet "$pattern" || outside="$outside $pattern"
    done
    if [ -z "$outside" ]; then
      ok "key '$label': from=\"$from\""
    else
      fail "key '$label' allows addresses outside $SUBNET:$outside"
    fi
  done <"$keys"
  [ "$count" -gt 0 ] || warn "$keys has no keys"
fi

# --- Emergency entrance ------------------------------------------------------

section "Emergency entrance (hoster console)"
if [ "$IS_ROOT" -eq 0 ]; then
  skip "local password of $ACCOUNT (needs root: passwd -S)"
else
  pw_state="$(passwd -S "$ACCOUNT" 2>/dev/null | awk '{ print $2 }')"
  case "$pw_state" in
    P) ok "$ACCOUNT has a local password (console login possible)" ;;
    L) fail "$ACCOUNT's password is locked: no console login" ;;
    NP) fail "$ACCOUNT has no password: no console login" ;;
    *) fail "cannot read the password state of $ACCOUNT" ;;
  esac
fi

if command -v at >/dev/null 2>&1 && [ "$(systemctl is-active atd 2>/dev/null)" = "active" ]; then
  ok "at/atd available for timed rollbacks"
else
  warn "at/atd not available: no timed rollback for risky steps (apt install at)"
fi

printf '\n'
if [ "$FAILED" -eq 0 ]; then
  echo "Result: all checks passed."
else
  echo "Result: at least one check FAILED."
fi
exit "$FAILED"
