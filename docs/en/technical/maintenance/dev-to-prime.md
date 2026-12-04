# Ship changes from dev to Prime

Dev checkout: `/var/www/deploy/soda_scs_manager_deployment`. Prime checkout: `/var/deploy/soda_scs_manager_deployment`. `.env` is not committed and is not copied from dev to Prime.

There are two paths. Take the one that matches the change. When both changed, push path A on dev first. On Prime, check out the deployment first and recreate the manager container only at the end of path B.

## Short recipe

1. **On dev:** `/scs-release-prep` (skill) — commits, changelogs, tags, `plans/push-plan.txt`. Details: [Release prep](release-prep.md).
2. **On dev:** `01_scripts/global/push-release-plan.bash` (try `--dry-run` first). Finish the manual steps during the push (for example the drupal.org release node) and wait until the image builds are green.
3. **On dev:** `/prime-deploy` ([Steer Prime from dev](#steer-prime-from-dev)). It runs `ssh prime check`, shows the plan and, after your yes, `ssh prime apply`. It then checks the result and adds the WissKI component version.
4. **On Prime, by hand:** only what the wrapper cannot do. The push plan lists these steps as `todo Prime (manual)`: systemd units (`sudo`), Nextcloud repair, Keycloak console, new `.env` values and settings, drush commands from the changelog.

Step 3 without the dev host, logged in on Prime:

```bash
cd /var/deploy/soda_scs_manager_deployment
./01_scripts/global/update-stack.bash --prime --check   # plan only, changes nothing
./01_scripts/global/update-stack.bash --prime --apply   # after reading the plan
```

Paths A and B below remain the reference for what those steps do.

## What `--prime` does on Prime

`update-stack.bash --prime` runs the Prime side of both paths: path A steps 2 and 3, and path B step 5.

`--check` shows which repos move to which recorded pointer (with the commit log), what is built, recreated and copied, which systemd units differ, the new CHANGELOG sections, the current Drupal checks, and the WissKI component version values to enter in Manager settings. It exits with 1 when something blocks the update, for example uncommitted changes.

`--apply` then:

1. fast-forwards the deployment and runs `git submodule update --init --recursive` without `--remote`,
2. copies a changed override source into `scs-manager-stack/`, unless the copy there has local edits (the project website is left alone, see [The project website stays outside](#the-project-website-stays-outside)),
3. installs changed systemd units when run as root, otherwise lists the `sudo` commands,
4. dumps all databases to `/srv/backups/pre-update/<timestamp>/` before the first container is recreated, and runs `backup-nextcloud.bash` when the Nextcloud version changes,
5. builds and recreates the affected containers (table in [step 3](#3-recreate-the-containers-that-changed)),
6. pulls the SCS Manager image and follows its log ([path B, step 5](#5-start-the-image-on-prime)), but only when the container has no module or theme bind mount,
7. pulls the newest `wisski-base-image-production` SemVer tag onto the host (cache only; running WissKI stacks are not recreated),
8. checks `docker compose ps`, `drush updatedb:status`, `drush scs:check --problems`, the enabled themes and `occ status` of Nextcloud: a pending database or app upgrade (`needsDbUpgrade`) makes Nextcloud answer every request with 503 while the container looks healthy, so the script runs `occ upgrade` when this run wrote a database snapshot, and fails otherwise,
9. prints the manual steps that are left: `sudo` commands, the Nextcloud repair, the bold lines from the CHANGELOGs, and the WissKI component version values to enter at `/admin/config/soda-scs-manager/wisski-versions/add` (Version, WissKI-Stack, WissKI Image, Package Environment, Default Data Model Recipe, Starter Recipe) when a newer image is not yet configured.

Options: `--no-snapshot` skips the database dump, `--since <commit>` sets the deployment commit to compare from (default: the last successful `--prime --apply`), and `--offline` plans without fetching. Git reads public repos over HTTPS when the SSH key needs a passphrase.

`SCS_MANAGER_IMAGE_VERSION` is only shown. With a full version such as `3.3.1`, no newer manager image arrives until the line says `3`.

### Issues on Prime

Commits that belong to a GitHub issue carry `Refs #n` (own repo) or `Refs owner/repo#n` in their message. `--check` and `--apply` list these issues for all repos that move. After a green `--apply`, the `/update-stack` skill checks what each issue expects on Prime, drafts one comment per issue and, after you confirm, posts it and closes the issues that are done. Which repo tracks which issue: `.cursor/rules/issue-tracking.mdc`.

#### GitHub CLI on Prime

Once per host, as the user who runs Claude Code on Prime:

```bash
sudo apt install gh
gh auth login --with-token < token.txt   # then delete token.txt
gh auth status
```

Use a fine-grained personal access token for the organization `soda-collections-objects-data-literacy`, limited to the repos in the issue-tracking rule, with **Issues: read and write** (Metadata: read is added automatically). It needs no code access. Without `gh`, the skill shows the comments for you to post.

## Steer Prime from dev

Instead of logging in to Prime, the `/prime-deploy` skill runs the same update from the dev host: `ssh prime check`, `ssh prime apply`, logs, Drupal checks and the WissKI component version. It uses its own SSH key that can do nothing on Prime except call a fixed wrapper.

`apply` covers paths A and B on Prime: it checks out the deployment and submodules, copies the overrides, takes a snapshot, rebuilds or recreates the changed services, starts the new manager image and pulls the newest WissKI image. That is why the push plan has no `git pull` or `docker compose` lines for Prime, only `todo Prime: /prime-deploy`. It needs everything pushed first: Prime follows `origin/main` of the deployment.

**Security model.**

- The private key `scs-prime` exists only on your workstation and has a passphrase. It reaches the dev host through the agent forwarding of your editor's remote session, so access exists only while you are connected and have loaded the key (`ssh-add -t 2h`). Other users on the dev host cannot read your agent socket; root on the dev host can while you are connected, which only a FIDO2 key (`ed25519-sk`, one touch per connection) prevents.
- On Prime the key is limited by `from=` (only the dev host's tunnel address, see [Access through WireGuard](#access-through-wireguard)), `restrict` (no forwarding, no terminal) and `command=` (only `/usr/local/bin/scs-prime-remote`). The wrapper allows a fixed list of subcommands and checks every argument; there is no shell, no `sudo`, no free `docker` call.
- The wrapper is a root-owned copy. A `git pull` on Prime does not change what the key may do; that needs a reinstall by you.
- Each call is logged to syslog with the tag `scs-prime-remote` (`journalctl -t scs-prime-remote`).

**Setup, once.**

1. Workstation: `ssh-keygen -t ed25519 -f ~/.ssh/scs-prime` (with a passphrase; `-t ed25519-sk` with a hardware key).
2. Dev host, your user: copy `scs-prime.pub` to `~/.ssh/scs-prime.pub` (`chmod 600`) and add to `~/.ssh/config`:

    ```
    Host prime
      HostName <Prime tunnel address>
      User <deploy user on Prime>
      IdentityFile ~/.ssh/scs-prime.pub
      IdentitiesOnly yes
      ControlMaster auto
      ControlPath ~/.ssh/cm-%C
      ControlPersist 20m
    ```

    `IdentityFile` points to the public half: ssh then offers only this key from the agent.

3. Prime: install the wrapper and authorise the key for the deploy user (member of the `docker` group):

    ```bash
    sudo install -o root -g root -m 755 \
      /var/deploy/soda_scs_manager_deployment/01_scripts/global/prime-remote.bash \
      /usr/local/bin/scs-prime-remote
    ```

    In `~/.ssh/authorized_keys`:

    ```
    from="<dev host tunnel address>",restrict,command="/usr/local/bin/scs-prime-remote" ssh-ed25519 AAAA… scs-prime-remote
    ```

4. Prime: limit your normal key, which the agent also forwards to the dev host, to your workstation's tunnel address: `from="<workstation tunnel address>"` in front of its line in `authorized_keys`. When the dev host is a VM behind the workstation's NAT, both share one address and this no longer keeps the key away from the dev host.

**Each session.** On the workstation `ssh-add -t 2h ~/.ssh/scs-prime`, then `/prime-deploy` on dev. `ssh prime help` lists the commands. `apply` runs detached on Prime and keeps going when the connection drops; `ssh prime apply-log --follow` reattaches.

**Demo versions.** A demo version built on dev moves to Prime as one archive. On dev, `docker exec -u www-data manager--drupal--app drush soda_scs_manager:demo-export <version>` writes `demo-v<version>.tar.gz` and its `.sha256` file to `/srv/backups/scs-manager/snapshots/_demo-templates/_exports/`. Copy both from your workstation with your normal key (through the tunnel) into `/srv/backups/scs-manager/snapshots/_demo-templates/_incoming/` on Prime, e.g. `scp -3 dev:…/_exports/demo-v<version>.tar.gz{,.sha256} prime-admin:…/_incoming/`; the deploy user needs write access there once (`sudo install -d -o <deploy user> -g www-data -m 2775 …/_incoming`). Then `ssh prime demo-import demo-v<version>.tar.gz [--activate]`; the wrapper reads only bare `demo-v*.tar.gz` names from that directory, and the module checks the checksum, the entries and the version. `ssh prime demo-versions` lists the versions; `ssh prime demo-account` sets up the service account `scs_demo` after `SCS_DEMO_ACCOUNT_PASSWORD` is in Prime's `.env` and the manager container was recreated.

**Limits.** Git on Prime has no agent through this key, so it reads public repos over HTTPS; a private repo needs credentials on Prime. `sudo` steps (systemd units) and anything outside the wrapper stay manual on Prime.

### Access through WireGuard

SSH on Prime accepts logins only through a WireGuard tunnel; from outside, port 22 is closed on the host itself and only the tunnel's UDP port is open. The tunnel does not care about the client's public address, so a dev host or workstation behind a home connection with a daily changing address works as well.

| Part | Where | Why |
|---|---|---|
| Hub `wg0`, `10.14.14.1/24`, UDP 51820 | Prime, host service `wg-quick@wg0` | comes up at boot and keeps working when the Docker daemon does not; no forwarding, no NAT |
| Client `wg-prime`, e.g. `10.14.14.2/32` | workstation, `wg-quick@wg-prime` | split tunnel: only `10.14.14.0/24` goes through it |
| Dev VM | behind the workstation's NAT | needs no tunnel of its own, it arrives as the workstation's address; a dev host elsewhere gets its own peer |
| sshd | Prime, all addresses, `AllowUsers <user>@10.14.14.0/24` | bound to the tunnel address, sshd would not start when `wg0` is missing at boot; `AllowUsers` refuses every login from outside the tunnel, without touching Docker's firewall rules; keys only from `authorized_keys`, so the check below sees all of them (Ubuntu also reads `authorized_keys2`) |
| SSH guard | Prime, nftables table `ssh_wireguard_only`, unit `ssh-wireguard-only.service` | drops TCP 22 except on `wg0` and `lo`; its own table touches nothing else, so Docker's rules and the containers' traffic stay as they are; loads at boot before the network, independent of Docker |
| `authorized_keys` | Prime | every key carries `from=` with a tunnel address |
| Emergency entrance | the hoster's console and rescue system | out of band: a local password login on the console (on a dedicated server a KVM console on request), independent of sshd and the network; the rescue system boots after a reset from the hoster's web interface. No SSH path bypasses the tunnel. |

Pick a subnet that no other tunnel on your machines uses; `10.14.14.0/24` is the default of the examples and the check script. The examples are in `00_custom_configs/wireguard/` and keep the private keys in separate files.

No host firewall (ufw) is needed for this. On a Docker host, `ufw enable` would also block containers that reach the host through `host-gateway` (the manager and Nextcloud reach Keycloak that way), and ports Docker publishes bypass ufw anyway.

Every account that logs in over SSH must be in `AllowUsers` and reach Prime through the tunnel: each user gets their own peer (see "Another user" below). SSH to Prime from Prime itself (`localhost`) is refused as well.

**Rollback.** Each step that can lock you out starts with an `at` job that restores the old state after 10 minutes. Keep a second session open, test in a new one, then delete the job (`atq`, `atrm <number>`).

**Setup, once.**

1. Prime: the emergency entrance first. Your admin user needs a local password (`sudo passwd -S <admin user>` shows `P`; else `sudo passwd <admin user>`). Log in once through the hoster's console and know how to boot its rescue system.
2. Prime: the hub. First check that no Docker network or other route uses the subnet (`ip route | grep '^10\.14\.'` prints nothing), and that the inotify limit has room: on a host with many containers, root reaches the default of 128 instances, and `systemctl enable` then fails with `Failed to allocate directory watch: Too many open files`.

    ```bash
    echo 'fs.inotify.max_user_instances = 1024' | sudo tee /etc/sysctl.d/60-inotify.conf
    sudo sysctl --system
    sudo apt install wireguard at
    sudo systemctl enable --now atd
    sudo sh -c 'umask 077; [ -e /etc/wireguard/wg0.key ] || wg genkey > /etc/wireguard/wg0.key; wg pubkey < /etc/wireguard/wg0.key > /etc/wireguard/wg0.pub'
    sudo install -m 600 /var/deploy/soda_scs_manager_deployment/00_custom_configs/wireguard/prime-wg0.conf.example /etc/wireguard/wg0.conf
    sudoedit /etc/wireguard/wg0.conf    # the workstation's public key from step 3
    sudo systemctl enable --now wg-quick@wg0
    ```

3. Workstation: the client, from `00_custom_configs/wireguard/client-wg-prime.conf.example`.

    ```bash
    sudo sh -c 'umask 077; [ -e /etc/wireguard/wg-prime.key ] || wg genkey > /etc/wireguard/wg-prime.key; wg pubkey < /etc/wireguard/wg-prime.key'
    sudo install -m 600 client-wg-prime.conf.example /etc/wireguard/wg-prime.conf
    sudoedit /etc/wireguard/wg-prime.conf    # Prime's public key and public address
    sudo systemctl enable --now wg-quick@wg-prime
    ping -c3 10.14.14.1
    ssh <admin user>@10.14.14.1 true
    ```

    Works → point `prime` (dev host) and your admin alias (workstation) in `~/.ssh/config` to `HostName 10.14.14.1`.

4. Prime: `from=` on every key in `~/.ssh/authorized_keys` of the admin and the deploy user, with rollback:

    ```bash
    cp ~/.ssh/authorized_keys ~/.ssh/authorized_keys.pre-vpn
    echo "cp ~/.ssh/authorized_keys.pre-vpn ~/.ssh/authorized_keys" | at now + 10 min
    ```

    ```
    from="10.14.14.2" ssh-ed25519 AAAA… admin
    from="10.14.14.2",restrict,command="/usr/local/bin/scs-prime-remote" ssh-ed25519 AAAA… scs-prime-remote
    ```

    Test in a new session (`ssh <admin alias> true`; on the dev host `ssh prime help`), then delete the job.

5. Prime: logins only from the tunnel, with rollback. Only when every account that logs in over SSH has its own peer and works through the tunnel (see "Another user" below); anyone else is locked out from here on. List every such account:

    ```bash
    printf '%s\n' 'PermitRootLogin no' 'AuthorizedKeysFile .ssh/authorized_keys' 'AllowUsers <admin user>@10.14.14.0/24 <deploy user>@10.14.14.0/24' | sudo tee /etc/ssh/sshd_config.d/10-wireguard-only.conf
    sudo sshd -t
    echo 'rm -f /etc/ssh/sshd_config.d/10-wireguard-only.conf; systemctl try-reload-or-restart ssh' | sudo at now + 10 min
    sudo systemctl try-reload-or-restart ssh
    ```

    Test in a new session through the tunnel (`ssh <admin alias> true`; on the dev host `ssh prime help`), and from outside: `ssh <admin user>@<Prime public address> true` must end with `Permission denied`. Then delete the job.

    Then close port 22 from outside, with the SSH guard from `00_custom_configs/wireguard/` and a rollback:

    ```bash
    cd /var/deploy/soda_scs_manager_deployment/00_custom_configs/wireguard
    sudo install -d /etc/nftables.d
    sudo install -m 644 ssh-wireguard-only.nft /etc/nftables.d/
    sudo install -m 644 ssh-wireguard-only.service /etc/systemd/system/
    sudo nft -c -f /etc/nftables.d/ssh-wireguard-only.nft    # syntax check, changes nothing
    echo 'systemctl disable --now ssh-wireguard-only' | sudo at now + 10 min
    sudo systemctl daemon-reload
    sudo systemctl enable --now ssh-wireguard-only
    ```

    Open sessions through the tunnel keep running. Test in a new session through the tunnel, and from outside: `ssh -o ConnectTimeout=5 <admin user>@<Prime public address>` must time out. Then delete the job.

6. Prime: `sudo bash 01_scripts/global/prime-access-check.bash` checks sshd, its `AllowUsers` and the single key file, the SSH guard, the host firewall, the WireGuard unit and their independence from Docker, `from=` on every key and the local password; exit code 1 on a failure. `--user <deploy user>` checks that user's keys.
7. Reboot test, in a maintenance window (the stack stops for a moment): `sudo reboot`, then `ssh <admin alias>` through the tunnel and the check script again. Do not stop the Docker daemon to test: the check script proves that `wg-quick@wg0` does not depend on it.

**Another user.** Each person and each device gets its own peer: its own tunnel address and key pair, never shared. `scs-wg-peer` on Prime does the WireGuard part; install it once, root-owned like the wrapper:

```bash
sudo install -o root -g root -m 755 \
  /var/deploy/soda_scs_manager_deployment/01_scripts/global/wg-peer.bash /usr/local/sbin/scs-wg-peer
sudo apt install zip qrencode    # optional: zip instead of tar.gz, a QR code for the phone apps
```

1. Prime: `sudo scs-wg-peer add <login>` (a second device: `sudo scs-wg-peer add <login>-laptop --user <login>`). It takes the next free address, adds the peer live (no tunnel restart) and to `wg0.conf` with a preshared key, adds `<login>@10.14.14.0/24` to `AllowUsers` once that drop-in exists, and writes a zip with `wg-prime.conf`, `wg-prime.png` and `LIESMICH-README.txt` (setup per system, test with the host key fingerprint, what to do on loss) to `/root/wg-peers/`.
2. The zip holds the device's private key: hand it over in person or through an end-to-end encrypted messenger, never by plain e-mail, then delete it on Prime (`sudo rm /root/wg-peers/<file>`).
3. Prime: `from="10.14.14.<n>"` in front of the user's keys in their `authorized_keys` (several devices: `from="10.14.14.3,10.14.14.6"`).
4. The user imports `wg-prime.conf` (WireGuard app: "Import tunnel from file" or scan the QR code; Linux: to `/etc/wireguard/`, then `sudo systemctl enable --now wg-quick@wg-prime`) and runs `ssh <login>@10.14.14.1`. `sudo scs-wg-peer list` shows the last handshake.

To remove a device: `sudo scs-wg-peer remove <name>` (live, from `wg0.conf`, and from `AllowUsers` when it was the login's last device), then its address from `from=`.

**When something fails.**

| Situation | Way in |
|---|---|
| Docker daemon down | the tunnel and sshd do not depend on it: `ssh <admin alias>`, then `sudo journalctl -u docker -b` |
| Tunnel down (unit, keys, port) | hoster console: `sudo systemctl status wg-quick@wg0`, `sudo wg show`, `sudo journalctl -u wg-quick@wg0 -b` |
| `AllowUsers` locks you out | hoster console: `sudo rm /etc/ssh/sshd_config.d/10-wireguard-only.conf`, `sudo systemctl try-reload-or-restart ssh` |
| SSH guard locks you out | hoster console: `sudo systemctl disable --now ssh-wireguard-only` |
| Host firewall locks you out | hoster console: `sudo systemctl disable --now host-firewall` |
| sshd does not start | hoster console: `sudo sshd -t`, `sudo journalctl -u ssh -b` |
| No console login (password lost) | the hoster's rescue system: mount the disk, fix `/etc/shadow`, `authorized_keys`, the sshd configuration or remove the SSH guard's unit |
| Your public address changed | nothing to do: the client dials out, `from=` checks the tunnel address |

### Host firewall

Dev and Prime run the same host firewall: the nftables table `inet host_firewall` from `00_custom_configs/host-firewall/`, loaded by `host-firewall.service` at boot, before the network and Docker. It is its own table, like the SSH guard: Docker's tables stay untouched, so a Docker restart keeps both, and the firewall does not need Docker. No `nftables.service`: its `/etc/nftables.conf` starts with `flush ruleset`, which would also delete Docker's rules.

| Chain | Rule |
|---|---|
| input (default drop) | allowed: `lo`, established connections, `wg0`, the Docker bridges (`docker0`, `br-*`: containers reach Keycloak through `host-gateway`), ICMP and ICMPv6, TCP 22 (on Prime the SSH guard then drops it outside `wg0`), TCP 80/443, UDP 51820, DHCP replies |
| forward | a connection from outside that Docker forwards to a published port passes only when its original port is 80 or 443 (set `public_tcp`); every other published port (e.g. `0.0.0.0:8080` in a compose file) is unreachable from outside. Exceptions for one outside address and port go into the set `forward_allow_v4` (today: the Cloudron behind `zsoda.de` and `sammlungen.io`, which proxies to the project website's Varnish on 3099 because there is no wildcard DNS). Containers, the tunnel and the host itself still reach every port |

A new host service that must be reachable from outside needs a rule in `host-firewall.nft` first.

Install on Prime in three steps, through the tunnel, with a second session open the whole time (dev has no `at`: use only the `systemd-run` line there).

1. Trial run: the same rules, but nothing is dropped; what the firewall *would* drop goes to the kernel log.

    ```bash
    cd /var/deploy/soda_scs_manager_deployment/00_custom_configs/host-firewall
    sudo install -d /etc/nftables.d
    sudo install -m 644 host-firewall.nft /etc/nftables.d/
    sudo install -m 644 host-firewall.service /etc/systemd/system/
    sudo nft -c -f /etc/nftables.d/host-firewall.nft    # syntax check, changes nothing
    sed -e 's/policy drop;/policy accept;/' -e 's/^\( *\)ct status dnat drop$/\1ct status dnat counter/' \
      /etc/nftables.d/host-firewall.nft | sudo nft -f -
    ```

    Wait at least 30 minutes, use the sites and SSH as usual, then `sudo journalctl -k --since "-30min" | grep 'host-firewall .* drop:'`. Each line is a packet that would have been dropped. Expected: only scans from unknown addresses. A line with UDP 51820, `IN=wg0`, your own address or a service you need: stop here (`sudo nft delete table inet host_firewall`) and fix the ruleset.

2. Switch it on, with two independent rollbacks (`at` and a systemd timer: one is enough to undo it):

    ```bash
    echo 'systemctl disable --now host-firewall' | sudo at now + 10 min
    sudo systemd-run --on-active=15min --unit=host-firewall-rollback /usr/bin/systemctl disable --now host-firewall
    sudo systemctl daemon-reload
    sudo systemctl enable --now host-firewall
    ```

3. Test in a **new** session through the tunnel, the sites in the browser with a Keycloak login, and from outside a published port other than 80/443 (it must time out); `sudo bash 01_scripts/global/prime-access-check.bash` (its "Host firewall" section checks that UDP 51820, `wg0` and port 22 are still allowed). Only then cancel both rollbacks: `sudo atq`, `sudo atrm <n>`, `sudo systemctl stop host-firewall-rollback.timer`.

Dropped packets stay in the kernel log (a few per minute): `sudo journalctl -k | grep 'host-firewall .* drop:'`. After a change to `host-firewall.nft`: the same three steps (step 1 with the new file).

## Path A: deployment and submodules

This covers JupyterHub, Nextcloud, Keycloak, OpenGDB, WebProtégé, Voyager, Health, and Compose, overrides, and scripts in the deployment. It also covers `scs-manager-stack` when only its Compose changed, and not the module, a theme, or the pages.

### 1. Push on dev, from the inside out

Commit and push in the repo that holds the files. When that repo is a submodule, commit and push the new pointer in the repo above it. The chain ends in the deployment on `main`.

JupyterHub:

```bash
cd /var/www/deploy/soda_scs_manager_deployment/jupyterhub
git push
cd /var/www/deploy/soda_scs_manager_deployment
git add jupyterhub
git commit -m "Point JupyterHub at the hub change."
git push origin main
```

The same chain for `keycloak`, `scs-nextcloud-stack`, `open_gdb`, `webprotege`, `scs-health`, `scs-voyager`, `scs-project-website-stack`, and `scs-manager-stack`.

The Nextcloud app `scs_manager_integration` is a submodule of `scs-nextcloud-stack`. Push the app first, then the pointer in the Nextcloud stack, then the pointer in the deployment.

When the change is only in the deployment (`docker-compose.yml`, `00_custom_configs/`, `01_scripts/`), pushing `main` is enough.

### 2. Check out on Prime

`start.sh` also runs `git pull` and `git submodule update --init --recursive`, but then repeats the whole setup. For this update, run the two commands on their own:

```bash
cd /var/deploy/soda_scs_manager_deployment
git pull
git submodule update --init --recursive
```

Compose reads the overrides for JupyterHub, Keycloak, Nextcloud, OpenGDB, WebProtégé, Health, and Voyager straight from `00_custom_configs/`. For the SCS Manager it reads the gitignored copy in the stack. After a change to the source, replace the copy:

```bash
cp 00_custom_configs/scs-manager-stack/docker/docker-compose.override.yml scs-manager-stack/docker-compose.override.yml
```

When the unit files under `01_scripts/global/` changed, copy them to `/etc/systemd/system/` again and run `systemctl daemon-reload`. The commands are in [Pre-start steps](../initial-setup/pre-start-steps.md#host-preparation-once-per-host-before-startsh).

### 3. Recreate the containers that changed

A `git pull` does not change a container that is already running. `docker restart` does not load a new image or a new build.

| Changed | Command on Prime |
| --- | --- |
| JupyterHub | `docker compose up -d --build jupyterhub--jupyterhub--app` |
| Notebook image | `docker compose build jupyterhub--spawner--builder` |
| Nextcloud, same version | `docker compose up -d nextcloud--nextcloud--app` |
| Nextcloud app `scs_manager_integration` | `docker compose up -d nextcloud--nextcloud--app` |
| OnlyOffice | `docker compose pull nextcloud--ods--app && docker compose up -d nextcloud--ods--app` |
| Keycloak | `docker compose up -d --build keycloak--keycloak--app` |
| WebProtégé | `docker compose up -d --build webprotege--webprotege--app` |
| Health | `docker compose up -d --build health--health--app` |
| Voyager | `docker compose up -d --build voyager--voyager--app` |
| OpenGDB | `docker compose up -d --build` with the container that changed (`opengdb--nginx--edge`, `opengdb--rdf4j--db`, `opengdb--authproxy--proxy`, `opengdb--outproxy--proxy`) |
| Traefik, MariaDB, Portainer, image tag only | `docker compose pull <container> && docker compose up -d <container>` |
| SCS Manager Compose, without module, theme, or pages | `docker compose up -d manager--drupal--app` |

When the Nextcloud version changes, back up first and run the repair steps in [Updates](updates.md#updating-nextcloud). Stopping a recreate in the middle of the migration leaves the instance in maintenance mode.

### The project website stays outside

On Prime the project website (`scs-project-website-stack`) is run by hand and is not part of this path: its override copy on Prime differs from `00_custom_configs/` on purpose (its own build, bind mounts, the database `scs--database`, port 3099 for the outside proxy). `update-stack.bash --prime` does not copy that override and recreates no website container. Change the website on Prime directly. Its public `www` name is redirected by Traefik in the root `docker-compose.yml`, not by the website stack.

## Path B: SCS Manager module, theme, and pages

Dev bind-mounts the module and the theme from the checkouts. Prime runs the copies from the production image. Pushing the module or the theme on its own does not change Prime.

Order: pack the pages, push the theme, release the module, tag the image, pull it on Prime. Skip a step whose tree did not change.

### 1. Pack the pages into `content/sync`

The home page, its sections, and the menus live as YAML in the theme `scs_custom_theme`, directory `content/sync`. `content/manifest.yml` lists the node bundles, node UUIDs, and menus. The export reads those entities from the running dev site and rewrites the YAML files. The import on Prime creates or updates entities with a known UUID.

Dev has to be running. The export calls Drush in `manager--drupal--app`.

```bash
cd /var/www/deploy/soda_scs_manager_deployment/scs-manager-stack/volumes/drupal-root/web/themes/custom/scs_custom_theme
./content/export-content.bash
git status
git add content/sync content/manifest.yml
git commit -m "Update the shipped home page and legal pages."
git push origin main
```

### 2. Push the theme

The image build clones `scs_custom_theme` from branch `main`. Commits that are not on that branch are missing from the image. The manager UI styles live in `scs_custom_theme` (`assets/scss/manager/`), not in the module: a module release that needs new styles needs the theme on `main` first. Step 1 already pushed `scs_custom_theme` when only the pages changed.

```bash
cd /var/www/deploy/soda_scs_manager_deployment/scs-manager-stack/volumes/drupal-root/web/themes/custom/scs_custom_theme
git push origin main
```

### 3. Release the module

The production build installs `drupal/soda_scs_manager` at `^4.3` from Drupal.org. The `4.x` branch alone is not in the production image.

Move the `[Unreleased]` section in `CHANGELOG.md` into the new version before tagging. Replace `4.1.1` with the next tag, higher than the last one (`git tag -l '4.*' --sort=-v:refname | head -1`). `origin` is `git.drupal.org`. A tag on the GitHub fork alone is not enough.

```bash
cd /var/www/deploy/soda_scs_manager_deployment/scs-manager-stack/volumes/drupal-root/web/modules/custom/soda_scs_manager
git push origin 4.x
git tag 4.1.1
git push origin 4.1.1
```

Wait until the release is listed on [soda_scs_manager releases](https://www.drupal.org/project/soda_scs_manager/releases).

### 4. Tag the image

`git tag -l '3.*' --sort=-v:refname | head -1` in the image repo shows the last tag. Pushing `main` publishes only `:main`. Prime pins the major tag `3`. A version tag such as `3.3.5` sets `3.3.5`, `3.3`, and `3`.

```bash
cd /var/www/deploy/soda_scs_manager_deployment/repos/scs-manager-image
git push origin main
git tag 3.3.5
git push origin 3.3.5
```

Wait until [Publish SCS Manager Docker Images](https://github.com/soda-collections-objects-data-literacy/scs-manager-image/actions) is green. Replace `3.3.5` with the next tag.

Change the `^4.3` constraint only in `repos/scs-manager-image/.github/workflows/build-image.yml` when the line itself changes (`SODA_SCS_MANAGER_VERSION`, `SODA_SCS_MANAGER_DEV_VERSION`, `SCS_CUSTOM_THEME_REF`). Commit that file and push it with the tag.

### 5. Start the image on Prime

Do [path A, step 2](#2-check-out-on-prime) first when the deployment changed as well.

`SCS_MANAGER_MODE` stays `production`. `SCS_MANAGER_IMAGE_VERSION` stays `3`. That tag points at the newest release of major version 3. Change the line only for a new major (4.0). To roll back, set the full version instead, for example `3.3.4`.

These mount destinations must not appear. A bind mount hides the theme and the module from the image.

```bash
cd /var/deploy/soda_scs_manager_deployment
docker inspect manager--drupal--app --format '{{range .Mounts}}{{.Destination}}{{"\n"}}{{end}}' | grep -E 'scs_custom_theme|soda_scs_manager' || echo "no theme or module bind mount"
docker compose pull manager--drupal--app
docker compose up -d manager--drupal--app
docker compose logs -f manager--drupal--app
```

Leave the logs open until nginx is up. Then look for these lines:

- `Package set changed` — `drush updatedb -y` and `drush cr` ran. There is no `drush config:import` on an existing site.
- `Shipped content changed` — `content/import.php` ran. Entities with a known UUID are updated. New UUIDs are created.
- `ERROR:` — that step did not write its fingerprint. The next `docker compose up -d manager--drupal--app` tries it again.

A start that prints neither `Package set changed` nor `Shipped content changed` found both fingerprints unchanged and did nothing.

#### When Prime still has the bind mounts

Prime may still bind-mount the module and the theme from host checkouts, as dev does. Then a new image changes nothing, `drush scs:check` can be missing, and retired themes stay enabled. `update-stack.bash --prime --check` reports it as `SCS Manager image: SKIPPED`. The mounts live in the gitignored copy `scs-manager-stack/docker-compose.override.yml`, not in the source under `00_custom_configs/`.

**1. Check that the image is not older than the site.** Every update hook number the database knows must exist in the image. The image may have more; they run on start.

```bash
cd /var/deploy/soda_scs_manager_deployment
IMAGE=ghcr.io/soda-collections-objects-data-literacy/scs-manager-image-production:3
docker pull -q "$IMAGE"
# Schema version of the site
docker exec manager--drupal--app drush ev "echo \Drupal::service('update.update_hook_registry')->getInstalledVersion('soda_scs_manager');"; echo
# Module version and newest update hook in the image
docker run --rm --entrypoint sh "$IMAGE" -c 'd=/opt/drupal/web/modules/contrib/soda_scs_manager; grep -m1 "^version" $d/*.info.yml; grep -oE "^function soda_scs_manager_update_[0-9]+" $d/soda_scs_manager.install | grep -oE "[0-9]+$" | sort -n | tail -1'
```

If the newest hook in the image is lower than the schema version, stop: release the module and tag the image first (steps 3 and 4).

**2. Save what only exists on Prime.** Uncommitted edits in the host checkouts are lost once the image runs. Save them, apply them on dev and ship them with the next release.

```bash
BACKUP=/srv/backups/pre-update/$(date +%Y%m%d_%H%M%S)-manual; mkdir -p "$BACKUP"
M=scs-manager-stack/volumes/drupal-root/web/modules/custom/soda_scs_manager
git -C "$M" status --short
git -C "$M" diff > "$BACKUP/soda_scs_manager-prime-local.patch"
cp scs-manager-stack/docker-compose.override.yml "$BACKUP/scs-manager-stack.docker-compose.override.yml"
```

Do the same for the theme checkouts under `…/web/themes/custom/`.

**3. Remove the mounts and follow the major tag.** When the copy differs from the source only by the two mount lines (`diff scs-manager-stack/docker-compose.override.yml 00_custom_configs/scs-manager-stack/docker/docker-compose.override.yml`), copy the source over it. Otherwise delete the two lines by hand.

```bash
cp 00_custom_configs/scs-manager-stack/docker/docker-compose.override.yml scs-manager-stack/docker-compose.override.yml
sed -i 's/^SCS_MANAGER_IMAGE_VERSION=.*/SCS_MANAGER_IMAGE_VERSION=3/' .env
./01_scripts/global/update-stack.bash --prime --check   # now: "docker compose pull manager--drupal--app"
./01_scripts/global/update-stack.bash --prime --apply
```

The script dumps all databases first and then recreates the manager. Expect `Package set changed` (the new update hooks run, a retired theme is uninstalled) and usually `Shipped content changed`. Afterwards `drush scs:check --problems` and the theme check must be green. If a host timer shows `never ran` right after the start, wait for its next run: a heartbeat sent while the manager was restarting is lost.

Then remove theme checkouts the CHANGELOG retires, for example `…/web/themes/custom/soda_scs_manager_theme`, once `git status` and `git log --branches --not --remotes` show nothing local.

**4. Roll back if the manager does not come up.**

```bash
cp "$BACKUP/scs-manager-stack.docker-compose.override.yml" scs-manager-stack/docker-compose.override.yml
sed -i 's/^SCS_MANAGER_IMAGE_VERSION=.*/SCS_MANAGER_IMAGE_VERSION=3.3.1/' .env   # the version that ran before
docker compose up -d manager--drupal--app
```

If the database updates already ran, the old module may not match the new schema. Then also restore the dump that `--prime --apply` wrote to `/srv/backups/pre-update/<timestamp>/all-databases.sql.gz`, with all writing containers stopped.

### What stays on Prime

| Applied from the image | Left as it is |
| --- | --- |
| Composer packages, including `drupal/soda_scs_manager` at the constraint baked into the image | `soda_scs_manager.settings`, OpenID, roles, users, projects, and any other config already on the site |
| Pages and menu links in `scs_custom_theme/content/sync` | The front page, unless it is still `/node` |

Theme config that does not exist yet (the home-page content types) is installed. Config names that already exist are not replaced.

`SODA_SCS_MANAGER_VERSION` in the deployment `.env` is not read when the container starts. Compose selects the image with `SCS_MANAGER_MODE` and `SCS_MANAGER_IMAGE_VERSION` only.
