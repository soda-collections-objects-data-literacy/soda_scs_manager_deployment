# Security

What protects the SCS host (Prime), and against what. Setup and rollout
steps are in [Ship changes from dev to Prime](../maintenance/dev-to-prime.md);
this page only describes the measures.

## Overview

| Measure | Protects against |
|---|---|
| [VPN (WireGuard)](#vpn-wireguard) | SSH reachable from the internet: password guessing, key theft used from anywhere, attacks on sshd itself |
| [Host firewall](#host-firewall) | services reachable by accident: a container port published on all addresses, a new daemon on the host |
| [Restricted deploy key](#restricted-deploy-key) | a stolen or misused deploy key, or a compromised dev host, taking over Prime |
| [Reverse proxy (Traefik)](#reverse-proxy-traefik) | unencrypted traffic, request floods and scripted abuse, unauthenticated access to admin tools |
| [dev-manager on Prime](#dev-manager-on-prime) | the development Manager and its admin account reachable without login, frontend tests touching production or real services |
| [Emergency entrance and checks](#emergency-entrance-and-checks) | locking out the admins through one of the measures above |

## VPN (WireGuard)

**What exists**

- A WireGuard hub on Prime (`wg0`, `10.14.14.1/24`, UDP 51820). Every admin
  has their own peer with a fixed tunnel address; peers are added and removed
  with `scs-wg-peer` on Prime.
- sshd accepts logins only from the tunnel (`AllowUsers <user>@10.14.14.0/24`),
  only with keys, never as root, and reads keys only from
  `~/.ssh/authorized_keys`.
- An SSH guard (nftables table `ssh_wireguard_only`) drops port 22 on every
  interface except the tunnel.
- Every key in `authorized_keys` carries `from=` with a tunnel address.

**Protects against**

- Scans and password or key guessing on port 22: from the internet, port 22
  does not answer at all.
- A copied private key: it only works from inside the tunnel, and for that the
  attacker also needs that admin's WireGuard key.
- A mistake in one layer: sshd rules, the SSH guard and `from=` each block
  access from outside on their own.

WireGuard and sshd do not depend on Docker, so the way in still works when
the Docker daemon is down.

Details: [Access through WireGuard](../maintenance/dev-to-prime.md#access-through-wireguard).

## Host firewall

**What exists**

- An nftables table `host_firewall`, loaded at boot before the network and
  before Docker. It is its own table: Docker's rules stay untouched, and a
  Docker restart does not remove it.
- Incoming (input), default drop. Open from outside: HTTP and HTTPS (80, 443),
  WireGuard (UDP 51820) and SSH (port 22, which the SSH guard limits to the
  tunnel). The tunnel, the containers and the host itself are not limited.
- Forwarded to containers (forward): a port that a container publishes is
  reachable from outside only when the original port is 80 or 443. Exceptions
  for one outside address and port are listed in the set `forward_allow_v4`;
  today only the external proxy that serves the public project website (it
  fetches from the website's Varnish on port 3099).
- A few dropped packets per minute go to the kernel log
  (`host-firewall input drop:` / `host-firewall forward drop:`).

**Protects against**

- A container port published by mistake (`ports: "8080:80"` binds to every
  address and Docker opens it in its own rules): from outside it stays closed.
- A service on the host that listens on all addresses (a database, a debug
  port, a new tool): it is not reachable from outside.
- Bypassing Traefik: services are reached from outside only through Traefik
  on 80/443, so its TLS, rate limits and logins apply.

Details: [Host firewall](../maintenance/dev-to-prime.md#host-firewall).

## Restricted deploy key

**What exists**

- `/prime-deploy` runs on the dev host over `ssh prime` with its own key.
  On Prime that key may only call a fixed wrapper (`scs-prime-remote`): a list
  of commands such as `check`, `apply`, `status`, `logs`, each argument checked.
  No shell, no `sudo`, no free `docker` call, no forwarding; only from the dev
  host's tunnel address.
- The wrapper is a root-owned copy: a `git pull` on Prime cannot change what
  the key may do.
- No private key lies on Prime; git on Prime reads GitHub over HTTPS.

**Protects against**

- A compromised dev host or a leaked deploy key: the worst it can do is run
  the update and read logs, not get a shell or root on Prime.
- Prime being used to reach other systems: there is no key on it to steal.

Details: [Steer Prime from dev](../maintenance/dev-to-prime.md#steer-prime-from-dev).

## Reverse proxy (Traefik)

**What exists**

- HTTP is redirected to HTTPS; certificates come from Let's Encrypt.
- Only containers with `traefik.enable=true` get a route
  (`exposedbydefault=false`).
- Rate limits per source address: on the Manager, the project website and
  other web front ends (`rate-limit-high`), with separate, higher buckets for
  Keycloak and OnlyOffice.
- Login in front of admin tools: the database admin (phpMyAdmin) and the
  technical documentation sit behind a Keycloak login (forward auth); the
  Traefik dashboard behind a password.
- Internal routes for the project website accept only private addresses.

**Protects against**

- Eavesdropping and tampering on the way: every service is HTTPS only.
- Request floods and scripted abuse from single addresses.
- Admin tools reachable without login.

Details: [Traefik labels and commands](../knowledge-base/traefik-labels-and-commands.md),
the middlewares in the root `docker-compose.yml`.

## dev-manager on Prime

**What exists**

- A second, isolated SCS Manager for frontend work ([dev-manager](../initial-setup/dev-manager.md#on-prime)): its own database, Redis, volumes and code clones, and no credentials for any service.
- A Keycloak login in front of it (oauth2-proxy): only the realm roles named for it get through (a role `dev-manager` for the developers, so they need no admin rights), then the Drupal login. Under a public name the start script refuses to run it without that login.

**Protects against**

- The development image (debug output, no caches) and its admin account facing the internet without a login.
- Frontend experiments touching the production Manager or creating real services: it has no access to either.

## Emergency entrance and checks

**What exists**

- Out-of-band access through the hoster: a console login with a local
  password, and the rescue system. Neither depends on SSH, the tunnel or the
  firewall.
- A recovery table for each measure, e.g. `sudo systemctl disable --now host-firewall`
  on the console: the recovery table under [Access through WireGuard](../maintenance/dev-to-prime.md#access-through-wireguard).
- A firewall change is first loaded in a trial mode that only logs, then
  switched on with two automatic rollbacks, which are cancelled only after a
  test in a new session.
- `01_scripts/global/prime-access-check.bash`: a read-only check of all the
  above (sshd, WireGuard, SSH guard, host firewall, keys, emergency
  entrance). Run it on Prime with `sudo` after every change and after a
  reboot.

**Protects against**

- Locking everybody out through a wrong rule, a broken tunnel or a lost key.
- A measure that silently stopped working (unit disabled, rule missing after a
  reboot).

## Not covered here

- The applications themselves: logins, roles and permissions in the SCS
  Manager, Nextcloud, JupyterHub, WissKI and Keycloak, and keeping them
  updated (see [Maintenance](../maintenance/index.md)).
- Backups: see the backup scripts in the [scripts catalogue](scripts.md).
- No firewall at the hoster's network edge and no automatic banning of
  scanning addresses; the host firewall drops them on the host.
