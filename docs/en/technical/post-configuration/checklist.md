# Post-configuration checklist

> **Quick check:** `scs-drush scs:check --problems` (or *Reports → Status report* in the SCS Manager) checks settings, service reachability, the snapshot directory, the host timers, the job queues and the WissKI containers in one go. It exits with 1 when something fails. The items below explain what to fix.

Use this checklist after the whole environment has started (`docker compose up -d`) to ensure each service is correctly wired and configured.

---

## Keycloak

- [ ] **Client secrets** — Confirm that the secrets in `.env` match what is in the Keycloak realm. Pre-install writes the realm from the template using `JUPYTERHUB_CLIENT_SECRET`, `NEXTCLOUD_CLIENT_SECRET`, `SCS_MANAGER_CLIENT_SECRET`, `SCS_DBMS_CLIENT_SECRET`, `SCS_DOCS_CLIENT_SECRET`, `WEBPROTEGE_OIDC_CLIENT_SECRET`, and `KC_DIDMOS_CLIENT_SECRET`. If the realm was imported before these were set, re-run the Keycloak pre-install script or update each client’s secret in Keycloak Admin (Clients → &lt;client&gt; → Credentials).

- [ ] **Platform admin `scs_manager`** — Set `SCS_PLATFORM_ADMIN_EMAIL` and `SCS_PLATFORM_ADMIN_PASSWORD` in `.env` (no quotes, dollar signs, backslashes or commas). A fresh realm import creates `scs_manager` in groups `KC_ADMIN_GROUPS` and `KC_USER_GROUPS`. Keycloak does not import users into a realm that already exists; then run `bash 01_scripts/keycloak/ensure-platform-admin.bash`. That script sets the password only when it creates the user. This account is the application-realm admin. `KC_BOOTSTRAP_ADMIN_USERNAME` is a different account and only opens the Keycloak admin console. Membership in `KC_ADMIN_GROUPS` is what counts as admin:

  | Service | What the group grants |
  |---|---|
  | SCS Manager | Drupal role `administrator`, after `apply-openid-settings.bash` |
  | JupyterHub | Hub admin. The user group is still required to log in |
  | Technical docs | The realm role of the same name, checked by oauth2-proxy |
  | Drive | Nextcloud admin, only when `KC_ADMIN_GROUPS` is exactly `admin` |

  Use `KC_ADMIN_GROUPS=admin`. Drive copies the Keycloak group name, and Nextcloud's admin group is `admin`. With another name the members are no Drive admins, and Drive removes admin rights given there by hand at their next login (group provisioning drops every group that is not in the token); `pre-install.sh` and `ensure-platform-admin.bash` warn about it. The group does not make the account an OpenGDB admin, a WebProtégé `SystemAdmin`, or an admin of a single project. WebProtégé's local API account stays `scs-manager` (hyphen), created by `setup-api-key.bash`. If Drupal already has a local user named `scs_manager`, rename that user before the first SSO login, otherwise Drupal creates `scs_manager_1`. The role mapping still makes the SSO account an administrator.

  **Existing installation with another group name.** Move to `admin` in this order, so no admin loses the Drupal role `administrator` in between:

  1. Keycloak admin console, application realm: rename the group to `admin`, and the realm role of the same name as well. Members and role assignments stay.
  2. `.env`: `KC_ADMIN_GROUPS=admin`; also `OPEN_GDB_KEYCLOAK_ADMIN_GROUP` if it used the old name.
  3. Right after step 1, before anyone signs in: `bash 01_scripts/scs-manager-stack/apply-openid-settings.bash --check`, then without `--check`. Until then the role mapping still names the old group, and the next SSO login of an admin would remove the role.
  4. `docker compose up -d --force-recreate jupyterhub--jupyterhub--app core--docsauth--proxy`, so JupyterHub and the docs read the new name.
  5. After the next SSO login of each admin: delete the then empty Drive group with the old name (Drive, Users).

  **Existing installation without Drive group provisioning.** Drive makes the group's members admins only when it takes the groups from the token. The post-install hook `40-configure-user-oidc-bearer.sh` sets that up on a new instance; an instance set up before has it off, and then the admins are no Drive admins even with the right group name. Check it:

  ```bash
  docker exec -u www-data nextcloud--nextcloud--app php occ user_oidc:provider "SCS SSO Login" --output=json \
    | grep -o '"\(groupProvisioning\|mappingGroups\|groupWhitelistRegex\)":[^,}]*'
  ```

  `"groupProvisioning":true` and `"mappingGroups":"groups"` are right. Otherwise switch it on; the other provider settings stay:

  ```bash
  docker exec -u www-data nextcloud--nextcloud--app php occ user_oidc:provider "SCS SSO Login" \
    --group-provisioning=1 --mapping-groups=groups
  ```

  From the next SSO login on, Drive puts each account in all its Keycloak groups (admin group, user group, project groups) and removes it from every Drive group that is not in its token. Before switching it on, compare `occ group:list` with the Keycloak groups: members of a group that exists only in Drive lose it, and with it the group folders and shares of that group. Check those first. Accounts that are not in Keycloak (the local `admin`) do not change.

- [ ] **Docs technical SSO** — Client `https://${SCS_DOCS_DOMAIN}` (redirect `…/oauth2/callback`) protects `/en/technical/` and `/de/technical/` via oauth2-proxy. Access requires the Keycloak **realm role** named like `KC_ADMIN_GROUPS` (use `admin`), which the realm template assigns to the matching admin group. oauth2-proxy uses `OAUTH2_PROXY_ALLOWED_ROLES` (`realm_access.roles`). User guide paths (`/en/user/`, `/de/user/`) stay public. Ensure the client has the **roles** default scope.

- [ ] **Groups for JupyterHub and WissKI** — The realm defines group `/wisski_admin` (in `00_custom_configs/keycloak/templates/realm/scs-realm.json.tpl`). JupyterHub uses `KC_USER_GROUPS` (e.g. `user`) and `KC_ADMIN_GROUPS` from `.env` to decide who can log in and who is admin. Ensure users who should access JupyterHub are in the allowed group(s); put WissKI admin users in `wisski_admin`.

- [ ] **`scs_user` group** — Ensure the `scs_user` group exists in Keycloak (Realm → Groups). Create it if missing. Users who should access SCS services (e.g. JupyterHub, SCS Manager) are typically assigned to this group; align with `KC_USER_GROUPS` if JupyterHub is configured to use it.

- [ ] **GID / group mappings** — The realm has a client scope “groups” with mappers for `groups` (oidc-group-membership-mapper) and `gids` (user attribute `gid`, multivalued). JupyterHub’s `auth_state_groups_key` in `jupyterhub/jupyterhub/jupyterhub_config.py` expects `groups` and `gids` in the token. The JupyterHub Keycloak client **does not** include the “groups” scope in its default or optional client scopes in the realm template. For JupyterHub group-based access and spawner gids to work:
  - In Keycloak Admin: Realm → Clients → &lt;JupyterHub client&gt; → Client scopes → add the realm’s **groups** scope as default or optional.
  - If you use gids in the spawner, ensure the “groups” client scope (which includes the gids mapper) is assigned to the JupyterHub client so the token/userinfo contain `gids`.

- [ ] **User attribute `gid`** — If using gids for the JupyterHub spawner, set the `gid` attribute (or multiple values) on users in Keycloak: Users → &lt;user&gt; → Attributes.

---

## SCS Manager

- [ ] **OpenID config** — Pre-install writes `00_custom_configs/scs-manager-stack/openid/openid_connect.client.scs_sso.yml.tpl` to `scs-manager-stack/custom_configs/openid_connect.client.scs_sso.yml`. Ensure this config is imported/synced into Drupal (e.g. config sync or install profile).

- [ ] **OpenID behaviour** — After the first start of the manager run `bash 01_scripts/scs-manager-stack/apply-openid-settings.bash`. It shows the SSO button on `/user/login`, lets approved users get their Drupal account at the first SSO login, ends the Keycloak session on logout, and maps `KC_ADMIN_GROUPS` to the Drupal role `administrator`. Running it again sets only the mapping of `administrator`; mappings of other roles (e.g. `scs_user`) stay. A later SSO login removes that role from every account that is not in the group, also from admins who got it by hand. On a site that already has administrators run it with `--check` first: it lists the settings it would change and the current administrators, and saves nothing; add the ones who must stay admins to the Keycloak group before the real run. It does not link SSO accounts to existing Drupal users by e-mail. Without it the first SSO login fails with "Only administrators can register new accounts".

- [ ] **Snapshot host path** — Run `bash 01_scripts/scs-manager-stack/apply-snapshot-host-path.bash`. It stores the host side of the snapshot mount in the manager setting `snapshotHostPath` and pulls the helper image `alpine:latest`. Without it, snapshots and the demo import start helper containers on an empty directory and fail ("Helper container … exited with code 1").

- [ ] **Trusted hosts / proxy (SCS Manager)** — `00_custom_configs/scs-manager-stack/drupal/reverse-proxy.settings.php` and env `SCS_MANAGER_DRUPAL_TRUSTED_HOSTS` / `SCS_MANAGER_DRUPAL_PROXY_ADDRESSES` must match your deployment (include the `reverse-proxy` Docker network CIDR, e.g. `172.20.0.0/16`).

- [ ] **WissKI reverse proxy** — At `/admin/config/soda-scs-manager/settings` → WissKI: set **Drupal reverse proxy addresses** to `auto` for stacks behind Traefik (default on SCS). Existing Portainer stacks need `DRUPAL_PROXY_ADDRESSES=auto` and a wisski-base-image that runs `sync-reverse-proxy.sh`, then recreate the Drupal container. Use `none` only for standalone stacks without TLS edge (e.g. local dockerWissKI).

- [ ] **WissKI / Portainer** — Configure WissKI settings with the Portainer API token: endpoint (e.g. `1`), create/read/update/delete stack API URLs (e.g. `https://portainer.&lt;DOMAIN&gt;/api/stacks/...`). See the main README for the exact routes.

- [ ] **Docs and settings** — Confirm SCS Manager settings at `/admin/config/soda-scs-manager/settings`. If the product exposes a docs path, ensure the base URL or path is correct.

- [ ] **WebProtégé API key** — Once WebProtégé runs, `bash 01_scripts/webprotege/setup-api-key.bash` creates the service account `scs-manager` with the role `ProjectCreator`, generates its key and stores it in the manager settings. Done when `docker exec manager--drupal--app drush scs:check` reports no error for the WebProtégé API key.
- [ ] **WebProtégé application settings** — `bash 01_scripts/webprotege/set-application-settings.bash` sets WebProtégé's address to `https://${WEBPROTEGE_WEBPROTEGE_DOMAIN}` and its system notification address to `WEBPROTEGE_SYSTEM_NOTIFICATION_EMAIL` (empty: `SCS_PLATFORM_ADMIN_EMAIL`, only into an empty field). WebProtégé builds the links in its e-mails and permalinks from the address, and shows the banner "WebProtégé is not configured properly" while either value is empty. WebProtégé keeps the settings in memory, so the script recreates `webprotege--webprotege--app` when it changed something (`--no-restart` only prints the command); a second run changes nothing. Existing installs run it once as well. Done when the banner is gone and the WebProtégé log no longer says `Application host is not specified`.

- [ ] **SMTP config** — Ensure SMTP (outgoing mail) is configured and working in Drupal (e.g. Configuration → System → Basic site settings → SMTP Authentication Support, or the mail system in use). If SMTP is not working, user registration will fail because verification or welcome emails cannot be sent.

---

## Nextcloud mount sidecar

- [ ] **Host rshared bind** — `/var/lib/scs/nextcloud-mounts` exists and `findmnt -o PROPAGATION --target /var/lib/scs/nextcloud-mounts` contains `shared`. Prefer `systemctl enable --now scs-nextcloud-mounts.service` (unit file under `01_scripts/global/`). See [Nextcloud mount sidecar](../service-infrastructure/nextcloud-mount-sidecar.md).
- [ ] **Reconcile timer** — `systemctl list-timers scs-nextcloud-mount-reconcile.timer` lists the timer, and `systemctl status scs-nextcloud-mount-reconcile.service` shows both `drush` calls with `status=0/SUCCESS`. Without it, mounts stay missing after a sidecar restart until the next Drupal cron (every few hours). Install: see [Pre-start steps](../initial-setup/pre-start-steps.md#host-preparation-once-per-host-before-startsh).
- [ ] **Demo queue timer** — `systemctl list-timers scs-demo-queue.timer` lists the timer. Without it, a demo job whose background run did not start stays queued. Install: see [Pre-start steps](../initial-setup/pre-start-steps.md#host-preparation-once-per-host-before-startsh).
- [ ] **Demo project** — New users get a demo project only when an active demo version exists. (1) Set `SCS_DEMO_ACCOUNT_PASSWORD` and `SCS_DEMO_ACCOUNT_EMAIL` in `.env` (Keycloak needs the address, otherwise the SSO login as `scs_demo` stops at "Update Account Information"), recreate the manager (`docker compose up -d manager--drupal--app`) and run `docker exec -u www-data manager--drupal--app drush soda_scs_manager:demo-account`. (2) Either build a first version from a source project at `/admin/config/soda-scs-manager/demo-project`, or import an archive with `drush scs:demo-import <archive> --activate`; the checksum file `demo-v<version>.tar.gz.sha256` must lie next to the archive. (3) Needs the [snapshot host path](#scs-manager) step above. Done when `drush cget soda_scs_manager.settings demo` shows an `activeTemplateId` other than `0`. Details: [demo-project.md in the module](https://git.drupalcode.org/project/soda_scs_manager/-/blob/4.x/docs/technical/demo-project.md).
- [ ] **WissKI update queue timer** — `systemctl list-timers scs-wisski-update-queue.timer` lists the timer. Without it, a WissKI update whose background run did not start stays queued, and its page keeps showing "Update running". Install: see [Pre-start steps](../initial-setup/pre-start-steps.md#host-preparation-once-per-host-before-startsh).
- [ ] **Sidecar healthy** — `docker compose ps nextcloud-mounter` is healthy; no host port for `:5572`.
- [ ] **Manager wiring** — `scs-manager--drupal` is on `nextcloud-mounter-net`, has `NEXTCLOUD_MOUNTER_RC_*` / `NEXTCLOUD_MOUNTS_ROOT`, and binds mounts root → `/mnt/nextcloud-mounts` (`rslave`). Override lives in `00_custom_configs/scs-manager-stack/docker/`.
- [ ] **Project mount app password** — Once Nextcloud is installed, run `bash 01_scripts/scs-nextcloud-stack/setup-project-mount-password.bash`. It creates an app password for the account `scs-jupyter`, writes it as `NEXTCLOUD_PROJECT_MOUNT_APP_PASSWORD` into `.env` and recreates the manager. Without it the manager skips every project mount ("NEXTCLOUD_PROJECT_MOUNT_APP_PASSWORD is not set").
- [ ] **rc-API from Manager only** — `scs-drush scs:nextcloud-status` (or `curl` to `http://nextcloud-mounter:5572/core/pid`); WissKI containers cannot reach that host.
- [ ] **Secrets** — `NEXTCLOUD_MOUNTER_RC_PASS` set in `.env` (not empty); rotate by changing `.env` and recreating sidecar + Manager.
- [ ] **WissKI external mode** — New stacks get `NEXTCLOUD_MOUNT_MODE=external` and `NEXTCLOUD_USER_MOUNT_SOURCE=…/<owner>/<project-label>`; legacy sync stacks re-deployed after migration.

## Nextcloud

- [ ] **Reverse proxy, MIME, and .well-known URLs** — Custom nginx is copied from `00_custom_configs/scs-nextcloud-stack/reverse-proxy/nginx.conf` by `start.sh`. It handles:
  - `.mjs` files served with `application/javascript` MIME type
  - X-Forwarded-* headers passed to PHP (fixes reverse proxy security warning)
  - `.well-known` URLs for CalDAV, CardDAV, webfinger, nodeinfo (federation and discovery)

  Post-install hook sets `trusted_proxies`, `forwarded_for_headers`, `forwarded_host_headers`, `forwarded_proto_headers` in Nextcloud config. For an existing install, run: `01_scripts/scs-nextcloud-stack/apply-nextcloud-proxy-and-region.bash`.

  If `.well-known` warnings persist after updating nginx config, restart the reverse proxy: `docker compose restart nextcloud--nginx--edge`.

- [ ] **Maintenance window** — Post-install sets maintenance window (e.g. start hour 22, length 6). If the admin warning remains, set manually: `occ config:system:set maintenance_window_start --type integer --value=22` and `maintenance_window_length --type integer --value=6`.

- [ ] **Default phone region** — Set `NEXTCLOUD_NEXTCLOUD_DEFAULT_PHONE_REGION` in `.env` (e.g. `DE`) so the container and post-install hook can set `default_phone_region`. Or set inside the container: `occ config:system:set default_phone_region --value=DE`.

- [ ] **MIME type migrations and database maintenance** — If the admin panel reports "MIME-Type-Migrationen verfügbar" or database warnings (missing indices, columns, primary keys), run from repo root: `01_scripts/scs-nextcloud-stack/run-nextcloud-repair.bash`. This script runs all maintenance tasks including expensive repairs, and can take a long time on large instances.

- [ ] **MariaDB version** — Nextcloud recommends MariaDB 10.6–11.4 for this version. If you see a warning about MariaDB 11.5+, it is informational; consider planning an upgrade or DB version alignment later.

- [ ] **Email** — Configure the mail server either via environment variables (recommended) or admin UI:
  - **Via environment variables:** Add `NEXTCLOUD_NEXTCLOUD_MAIL_*` variables to `.env` (see [email setup guide](nextcloud-email.md)). Apply with `01_scripts/scs-nextcloud-stack/configure-nextcloud-email.bash` or restart Nextcloud container. Settings are applied automatically by post-installation hook for new installs.
  - **Via admin UI:** Settings → Administration → Basic settings → Email server. Set SMTP server, port, credentials. Use "Send email" button to test.

  Email is required for user registration, password resets, and notifications.

- [ ] **AppAPI deployment daemon** (optional) — If you want to install external apps (Ex-Apps) via AppAPI, register a default deployment daemon in Settings → Administration → AppAPI. This is only needed if you plan to use Nextcloud's external app ecosystem. Not required for core functionality.

- [ ] **Check logs** — Visit Settings → Administration → Logging to review any warnings or errors. Address issues as they appear. Common items: missing indices (run repair script), caching warnings (ensure Redis is running), background job warnings (check cron is working).

- [ ] **Apps** — Post-install hooks install `user_oidc`, OnlyOffice, Draw.io, Team Folders (`groupfolders`), and `scs_manager_integration`. Social Login is removed once `user_oidc` is configured. Verify with `occ app:list` that `groupfolders` and `scs_manager_integration` are enabled. Hooks do not run again on an existing instance. If Team Folders are missing, run the hook once (it installs `groupfolders` before enabling the integration app):

  ```bash
  docker exec -u www-data nextcloud--nextcloud--app \
    bash /docker-entrypoint-hooks.d/post-installation/22-install-scs-manager-integration.sh
  ```

  Then register folders for projects that already exist:

  ```bash
  docker exec manager--drupal--app drush soda_scs_manager:backfill-project-team-folders --all --grant-nc-access
  ```

- [ ] **OpenID / Social Login** — Configure the Social Login app with Keycloak:
  - Discovery URL or issuer: `https://&lt;KC_DOMAIN&gt;/realms/&lt;KC_REALM&gt;` (e.g. `https://auth.scs.test/realms/main`).
  - Client ID: same as the Nextcloud client in Keycloak (typically the value of `NEXTCLOUD_NEXTCLOUD_DOMAIN`, e.g. `https://drive.scs.test` or the domain used as client ID in the realm).
  - Client secret: value of `NEXTCLOUD_CLIENT_SECRET` from `.env`.
  - Redirect URL: must match the Nextcloud domain (e.g. `https://&lt;NEXTCLOUD_DOMAIN&gt;/apps/sociallogin/oidc/callback` or as required by the app).

- [ ] **OnlyOffice / Draw.io** — If the post-install hooks ran, confirm in Nextcloud admin that OnlyOffice and Draw.io are configured. Otherwise document or perform manual configuration.

---

## JupyterHub

- [ ] **Keycloak client** — Client ID and secret come from env (`CLIENT_ID` / `JUPYTERHUB_CLIENT_ID`, `CLIENT_SECRET` / `JUPYTERHUB_CLIENT_SECRET`). Callback and Keycloak URLs are set via env in the compose override. Ensure they match the Keycloak client’s redirect URIs and web origins.

- [ ] **Groups and gids** — Add the Keycloak “groups” scope to the JupyterHub client (see Keycloak section above) so `auth_state_groups_key` receives `groups` and `gids`. Confirm `KC_USER_GROUPS` and `KC_ADMIN_GROUPS` in JupyterHub’s env match Keycloak group names (e.g. `user` for allowed users, and the admin group name for admins).

---

## OpenGDB

- [ ] **Domain** — `OPEN_GDB_DOMAIN` is used for Traefik Host routing and AuthProxy `DJANGO_CSRF_TRUSTED_ORIGINS` / `DJANGO_ALLOWED_HOSTS`. Ensure it matches the public URL (e.g. `ts.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`).

- [ ] **Keycloak OIDC client (SSO)** — AuthProxy can sign users in via Keycloak alongside local username/password. Create a confidential OIDC client in the realm (Client authentication on) with redirect URI:
  ```
  https://${OPEN_GDB_DOMAIN}/accounts/oidc/keycloak/login/callback/
  ```
  Add a **Group Membership** mapper so the ID token carries a `groups` claim. Add a mapper for the repository list claim (default name `gdb_repos`, whitespace-separated repository ids; user- or group-attribute mapper). Create the role groups (defaults: `gdb-admins`, `gdb-repo-managers`) and assign users as needed. The realm template does **not** create this client yet — configure it in Keycloak Admin (or extend `scs-realm.json.tpl` in a follow-up).

- [ ] **SSO environment variables** — Set in the root `.env` (Compose maps them to AuthProxy `KEYCLOAK_*`):

  | `.env` variable | Purpose |
  |---|---|
  | `OPEN_GDB_KEYCLOAK_SERVER_URL` | Keycloak issuer, e.g. `https://${KC_DOMAIN}/realms/${KC_REALM}` (no trailing slash) |
  | `OPEN_GDB_KEYCLOAK_CLIENT_ID` | OIDC client id |
  | `OPEN_GDB_KEYCLOAK_CLIENT_SECRET` | OIDC client secret (must match Keycloak Credentials) |
  | `OPEN_GDB_KEYCLOAK_ADMIN_GROUP` | Keycloak group → AuthProxy `Admin` (e.g. `gdb-admins`; empty = no group maps to Admin) |
  | `OPEN_GDB_KEYCLOAK_REPO_MANAGER_GROUP` | Keycloak group → `Repository Manager` (default `gdb-repo-managers`) |
  | `OPEN_GDB_KEYCLOAK_REPOS_CLAIM` | Optional; claim name for repo ids (default `gdb_repos`) |

  If `OPEN_GDB_KEYCLOAK_SERVER_URL`, `OPEN_GDB_KEYCLOAK_CLIENT_ID`, or `OPEN_GDB_KEYCLOAK_CLIENT_SECRET` is unset, SSO stays disabled. After changing these vars, recreate AuthProxy: `docker compose up -d --force-recreate opengdb--authproxy--proxy`.

- [ ] **SSO behaviour** — On each SSO login, AuthProxy syncs role and per-repo access from the token claims (destructive: permissions not in the claims are removed). Upstream detail: `open_gdb/README.md` → *Single Sign-On (SSO) with Keycloak*.

---

## Project website (scs-project-website-stack)

- [ ] **DB and VCL** — Pre-install creates the database and user and generates Varnish VCL from a template. If you run the pre-install manually: the script is in `01_scripts/scs-project-page/pre-install.bash` and references `00_custom_configs/scs-project-website/varnish/default.vcl.tpl`, but the template file is at `00_custom_configs/scs-project-page/varnish/default.vcl.tpl`. Use the path under `scs-project-page` if the script fails. Ensure the generated VCL and DB are in use after startup.

---

## phpMyAdmin / DBMS (with Keycloak SSO)

- [ ] **phpMyAdmin SSO** — If using Keycloak SSO for phpMyAdmin, set in `.env`:
  - `SCS_DBMS_CLIENT_SECRET` — Must match the phpMyAdmin client in Keycloak (client ID: `https://${SCS_DBMS_DOMAIN}`)
  - `SCS_DBMS_FORWARD_AUTH_SECRET` — Random string for cookie signing
  - `SCS_DBMS_FORWARD_AUTH_ENCRYPTION_KEY` — Exactly 32 characters (e.g. hex) for cookie encryption
  - `COMPOSE_FILE` must include `00_custom_configs/phpmyadmin/docker/docker-compose.override.yml` (see `example-env`) so signon config files are mounted
  - Re-run Keycloak pre-install to add the phpMyAdmin client to the realm, or create the client manually with redirect URI `https://${SCS_DBMS_DOMAIN}/_oauth`

- [ ] **phpMyAdmin signon (per-user Keycloak credentials)** — phpMyAdmin reads `preferred_username` and `mariadb_password` from the Keycloak JWT. Users get a MariaDB account when they create an SQL component or when they are added to a project that has SQL databases; the password is synced to Keycloak `mariadb_password`. Project members can log into phpMyAdmin via SSO and access databases connected to their projects.

- [ ] **phpMyAdmin configuration storage (pmadb)** — To fix "Configuration storage … not OK", set `SCS_DBMS_PMA_PASSWORD` in `.env` (any random string), run `./start.sh` to create the phpmyadmin database and control user, then restart phpMyAdmin. See [phpMyAdmin configuration storage](https://docs.phpmyadmin.net/en/latest/setup.html#phpmyadmin-configuration-storage).

- [ ] **ERR_TOO_MANY_REDIRECTS** — If you see this, the OAuth token exchange is failing. See [DBMS SSO redirect loop](../troubleshooting/dbms-sso-redirect-loop.md): verify `SCS_DBMS_CLIENT_SECRET` matches Keycloak exactly, re-run Keycloak pre-install, or check redirect URI.

---

## Other services

- [ ] **Portainer** — On first visit, create the admin account. Create an [access token](https://docs.portainer.io/api/access#creating-an-access-token) for SCS Manager/WissKI. Add the GitHub Container Registry (ghcr.io) if you need to pull private images from the UI.

- [ ] **Traefik** — Dashboard and Let’s Encrypt certificates are configured via labels and env. Document or verify `SCS_TRAEFIK_*` (domain, email, basic auth username/hash) and any middleware ordering if relevant for your setup.
