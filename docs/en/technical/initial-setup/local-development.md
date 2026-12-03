# Local development (TLS)

The deployment expects public host names with Let's Encrypt certificates. On a laptop or a VM neither exists. The local development profile keeps every production code path (HTTPS, secure cookies, OIDC redirects) and replaces only the certificates: a local CA signs one wildcard certificate, and the containers that call each other over HTTPS trust that CA.

**Never use the profile on Prime.** Without it in `COMPOSE_FILE` nothing changes.

## What the profile does

`00_custom_configs/local-tls/docker/docker-compose.local-tls.yml`:

- Traefik serves the local certificate as its default certificate (file provider) and has no ACME resolver, so it never contacts Let's Encrypt. Each router that names the resolver `le` logs `Router uses a nonexistent certificate resolver` once at start; it still serves the local certificate.
- Traefik carries every public host name (`auth.`, `drive.`, `manager.` …) as a network alias on `reverse-proxy`. Server-to-server calls such as the manager's OIDC token request reach Keycloak through Traefik, as on Prime.
- The manager, Nextcloud, JupyterHub, phpMyAdmin and its forward-auth proxy, the docs proxy, Health and the rclone sidecar get a CA bundle with the local CA; WebProtégé gets a Java truststore with it, Keycloak a `truststore-paths` entry, the OnlyOffice Document Server `NODE_EXTRA_CA_CERTS`.

## Why not `*.localhost`

curl, and with it PHP in the manager and Nextcloud, resolves `localhost` and every `*.localhost` name to the loopback address itself, without DNS or `/etc/hosts`. The manager would connect to itself when it calls `https://auth.scs.localhost`. Use a reserved name instead, e.g. `SCS_BASE_DOMAIN=test` for `*.scs.test` (RFC 2606).

## Set up

1. In `.env`: `SCS_SUBDOMAIN=scs`, `SCS_BASE_DOMAIN=test`, and all `*_DOMAIN` values under `scs.test`.
2. Create the CA and the certificate:

   ```bash
   bash 01_scripts/global/local-tls.bash
   ```

   It keeps the CA in `local-tls-ca/` (`ca.key`, `ca.crt`; created once, git-ignored, mounted nowhere). The CA carries a name constraint: it can sign names under `scs.test` only, so `--extra-san` accepts only such names. Into `local-tls/` (git-ignored, mounted by the profile) it writes a copy of `ca.crt`, `scs.test.crt`/`.key`, `tls.yml`, `ca-bundle.crt` and, once the WebProtégé image is built, `webprotege-cacerts`. Run it again after `docker compose build` if it warned about the WebProtégé image. A `ca.key` left in `local-tls/` by an earlier version is moved to `local-tls-ca/`. On hosts whose CA bundle is not at `/etc/ssl/certs/ca-certificates.crt` (Fedora, RHEL), set `SCS_SYSTEM_CA_BUNDLE`.
3. Append the profile **last** to `COMPOSE_FILE` in `.env`:

   ```
   COMPOSE_FILE=…:00_custom_configs/local-tls/docker/docker-compose.local-tls.yml
   ```

   Settings that belong to one machine only (e.g. smaller MariaDB buffers on a VM with little RAM) go into a git-ignored `docker-compose.local.yml` after it.
4. Trust `local-tls/ca.crt` in the browser or the operating system of the machine you browse from. The name constraint limits it to this development domain; keep `local-tls-ca/` on the development machine. A CA made by an earlier version has no such constraint; the script warns about it. Deleting `local-tls-ca/` and `local-tls/ca.crt` gives a new one to trust; do the same after changing `SCS_SUBDOMAIN` or `SCS_BASE_DOMAIN`, where the script stops because the CA covers the old domain only.
5. Name resolution for the browser, e.g. in `/etc/hosts`:

   ```
   <host IP> scs.test manager.scs.test auth.scs.test drive.scs.test office.scs.test webprotege.scs.test dbms.scs.test docs.scs.test health.scs.test
   ```

   `/etc/hosts` has no wildcards, so every WissKI instance needs its own line (`<instance>.scs.test` and `raw.<instance>.scs.test`), on the development host as well, because the manager checks `raw.<instance>` from its container. A wildcard resolver such as dnsmasq (`address=/scs.test/<IP of the reverse-proxy network gateway>`) avoids that. Docker forwards container lookups to the nameservers in the host's `/etc/resolv.conf`, so let dnsmasq listen on a non-loopback address of the host and put that address there.
6. `./start.sh`, then `docker compose build` and `docker compose up -d` as described in [Pre-start steps](pre-start-steps.md).

## WissKI instances

- **Certificate:** a wildcard covers one level only, so `raw.<instance>.scs.test` needs its own SAN. Issue the certificate again with one `--extra-san` per instance; Traefik picks it up without a restart:

  ```bash
  bash 01_scripts/global/local-tls.bash --extra-san '*.my-wisski.scs.test'
  ```

- **CA trust:** WissKI instances are deployed by Portainer, so the profile cannot mount the bundle there. Until the stack has an option for it (soda-collections-objects-data-literacy/wisski-base-stack#1), copy it in after each (re)creation of the instance: `docker cp local-tls/ca-bundle.crt <instance>--drupal:/etc/ssl/certs/ca-certificates.crt`.

## Check

```bash
curl --cacert local-tls/ca.crt -o /dev/null -w '%{http_code}\n' https://manager.scs.test/user/login
docker exec manager--drupal--app curl -s -o /dev/null -w '%{http_code}\n' https://auth.scs.test/realms/main/.well-known/openid-configuration
docker logs core--traefik--edge 2>&1 | grep -ci acme
```

Expected: `302` (redirect to the SSO login), `200`, `0`.
