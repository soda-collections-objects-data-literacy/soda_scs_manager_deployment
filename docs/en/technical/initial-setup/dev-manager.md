# dev-manager (frontend development)

The dev-manager is a second SCS Manager for theme and frontend work, on a dev host or on Prime next to the production Manager. It shows every page of the Manager, but it creates nothing in JupyterHub, WebProtégé, the triplestore, MariaDB or Drive.

## What it is

`00_custom_configs/dev-manager/docker-compose.yml`, Compose project `dev-manager`, outside `COMPOSE_FILE`:

- `dev-manager--drupal--app` from the development image of `scs-manager-image`, with its own `dev-manager--mariadb--db` and `dev-manager--redis--cache` and its own volumes.
- Database and Redis are on the project network `dev-manager` only. Drupal also joins `reverse-proxy` for one Traefik route: `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`.
- No service credentials. From the root `.env` the script reads only `SCS_SUBDOMAIN`, `SCS_BASE_DOMAIN`, `SCS_MANAGER_IMAGE_VERSION`, `SCS_MANAGER_DEV_UID`/`SCS_MANAGER_DEV_GID`, `KC_REALM` and `KC_ADMIN_GROUPS`.
- Module and theme are host clones when both exist: by default `scs-manager-stack/volumes/drupal-root/web/modules/custom/soda_scs_manager` and `…/themes/custom/scs_custom_theme` inside the deployment repo, their own git repos (not submodules) that the repo ignores (`volumes/`). On a dev host the main Manager binds the same clones in development; on Prime it runs the image's code and binds nothing there. `DEV_MANAGER_MODULE_DIR`/`DEV_MANAGER_THEME_DIR` in `dev-manager.env` only for other paths. Without the clones, the image's code.
- With the clones, `dev-manager--theme--watch` (Node) rebuilds the theme's CSS from its SCSS on every save, the same output as `npm run build`.
- The module `fake_soda_scs_manager` (part of the SCS Manager project) answers the service calls with canned data. The script enables it when the code ships it. Without it, creating an application fails: the instance has no credentials, so it reaches no service.
  - It points every service setting to hosts under `fake.invalid` and answers those calls inside Drupal: Keycloak, Nextcloud (Drive and Team Folders), the Drive mounter, the RDF4J triplestore behind OpenGDB, WebProtégé, Portainer (stacks and containers), JupyterHub, the WissKI instances and the SQL databases. No request leaves the instance; a call without a fake fails with HTTP 503 and the log entry `No fake for …`.
  - The created applications exist only in the instance's state: projects, applications, health checks and deletion work, but there is no real WissKI, notebook or database behind them.
  - It installs only where `FAKE_SODA_SCS_MANAGER_ALLOWED=1` is set. The dev-manager's `docker-compose.yml` sets that, plus dummy values for the mounter and JupyterHub variables and a tmpfs at `/mnt/nextcloud-mounts`. A production Manager never has the variable.
- Login with local Drupal accounts. On Prime a Keycloak login comes first (see below).

## Use

```bash
01_scripts/dev-manager/dev-manager.bash up             # create or start; the first start installs the site (several minutes)
01_scripts/dev-manager/dev-manager.bash drush cr       # drush in the dev-manager
01_scripts/dev-manager/dev-manager.bash logs           # follow the logs
01_scripts/dev-manager/dev-manager.bash down           # remove it with its database and volumes
```

The first `up` writes `dev-manager.env` in the deployment root (git-ignored) with generated passwords. Log in as `admin` with `DEV_MANAGER_ADMIN_PASSWORD` from that file. `down` keeps the file, so the next `up` uses the same password.

Template and CSS edits show up on the next page load: `up` turns on Drupal's development settings (Twig debug, no Twig and render cache). New templates, hooks, libraries or routes still need `drush cr`.

## Host name

- With the [local development profile](local-development.md) the wildcard certificate covers `dev-manager.scs.test`; add the name to `/etc/hosts` of the machine you browse from, next to the other `*.scs.test` names.
- On a dev host with public names, Traefik asks Let's Encrypt for `dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`, which needs a DNS record for it. A public name needs the Keycloak login (as on Prime), or `DEV_MANAGER_ALLOW_NO_LOGIN=1` in `dev-manager.env` when the host is not reachable from outside; otherwise `up` stops.

## On Prime

On Prime the dev-manager runs next to the production Manager. It shares only Traefik and the network `reverse-proxy` with it; database, Redis, volumes and code are its own. Two things differ from a dev host:

- **Keycloak login first.** `dev-manager--auth--proxy` (oauth2-proxy, the same pattern as the technical docs) guards the route: only accounts with one of the realm roles in `DEV_MANAGER_ALLOWED_ROLES` (default `KC_ADMIN_GROUPS`) get through, then Drupal asks for its own login. The script adds it when `DEV_MANAGER_OIDC_CLIENT_SECRET` is set in `dev-manager.env`. Without it, `up` starts only on a local name (`.test`, `.localhost`) or with `DEV_MANAGER_ALLOW_NO_LOGIN=1`, so a public name never runs without the login.
- **Clones in the deployment repo.** The production Manager runs the image's code and binds nothing from `scs-manager-stack/volumes/`. The dev-manager binds the clones of theme and module at the default paths in the deployment repo, which the developers edit over the tunnel; one IDE window on the deployment repo shows them.

It is not part of `COMPOSE_FILE` and not touched by `/prime-deploy`; start and remove it by hand. No new port: Traefik serves it on 443, so the host firewall stays as it is.

Set up once, on Prime:

1. **Clones and group.** The clones go to the default paths in the deployment repo. One group for everybody who edits the code; files the container writes into the clones get the same group:

    ```bash
    sudo groupadd --force scs-frontend
    sudo usermod -aG scs-frontend <user>          # each developer; takes effect at their next login
    cd <deployment root>
    M=scs-manager-stack/volumes/drupal-root/web/modules/custom/soda_scs_manager
    T=scs-manager-stack/volumes/drupal-root/web/themes/custom/scs_custom_theme
    sudo install -d "$(dirname "$M")" "$(dirname "$T")"
    sudo git clone --branch 4.x https://git.drupalcode.org/project/soda_scs_manager.git "$M"
    sudo git clone --branch main https://github.com/soda-collections-objects-data-literacy/scs_custom_theme.git "$T"
    for d in "$M" "$T"; do
      sudo git -C "$d" config core.sharedRepository group
      sudo chgrp -R scs-frontend "$d" && sudo chmod -R g+rwX "$d"
      sudo find "$d" -type d -exec chmod g+s {} +
      # The clones belong to root; without this git refuses them as "dubious ownership".
      p="$(realpath "$d")"
      git config --system --get-all safe.directory | grep -qxF "$p" || sudo git config --system --add safe.directory "$p"
    done
    git status --short                             # the clones do not show: volumes/ is ignored
    getent group scs-frontend                      # the group id for DEV_MANAGER_DEV_GID
    ```

    The developers need to read the deployment repo to open it in the IDE (`namei -l <deployment root>` shows the path's permissions); `.env` and `dev-manager.env` stay mode 600.

    Pushing from Prime: no key lies on Prime. Connect with agent forwarding (`ssh -A`) and push over SSH, or push from your own machine.

2. **Keycloak client** in the realm `KC_REALM` (Clients → Create client), the same as the client of the technical docs: type OpenID Connect, Client ID `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`, client authentication on, standard flow only, valid redirect URI `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>/oauth2/callback`, web origin `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`. Copy the secret from Credentials. Then a realm role `dev-manager` (Realm roles → Create role), assigned to the developers: they get into the dev-manager without the admin role, which would also make them administrators of the Manager and of Drive.

3. **`dev-manager.env`** in the deployment root. `01_scripts/dev-manager/dev-manager.bash up` writes it with passwords and stops on Prime, because the secret is missing. Then set:

    ```
    DEV_MANAGER_OIDC_CLIENT_SECRET=<secret from step 2>
    DEV_MANAGER_DEV_GID=<id of scs-frontend>
    DEV_MANAGER_ALLOWED_ROLES=dev-manager,<KC_ADMIN_GROUPS>
    ```

    `DEV_MANAGER_MODULE_DIR` and `DEV_MANAGER_THEME_DIR` stay unset: the script uses the clones from step 1. The file holds passwords and the client secret: mode 600, never in git.

4. `01_scripts/dev-manager/dev-manager.bash up` again. Test in a private browser window: `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>` first sends you to Keycloak; an account without one of the allowed roles is refused.

Running the script, including `drush cr`, needs Docker rights on Prime (the `docker` group, which amounts to root). Developers do not need them: see the next section.

## Frontend work

How a developer works on the theme in the dev-manager on Prime. Only the group `scs-frontend`, a Keycloak account with the role `dev-manager` and the dev-manager's Drupal login are needed; no Docker rights, no `sudo`.

**Access.** An admin gives you a WireGuard peer and an SSH account in the group `scs-frontend` ([Access through WireGuard](../maintenance/dev-to-prime.md#access-through-wireguard)), the Keycloak role `dev-manager` and the Drupal password of the dev-manager (`DEV_MANAGER_ADMIN_PASSWORD` in `dev-manager.env`, user `admin`). Bring the tunnel up, then open `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`: Keycloak first, then the Drupal login.

**Edit.** Open the deployment repo over SSH, for example with VS Code *Remote - SSH* on the Prime host. The theme is `scs-manager-stack/volumes/drupal-root/web/themes/custom/scs_custom_theme` in it: its own git repo, ignored by the deployment repo, so its changes never show up in the deployment's git status. VS Code's source control picks up the theme repo once a file from it is open; in a terminal, run git inside the clone. Work on a branch:

```bash
cd scs-manager-stack/volumes/drupal-root/web/themes/custom/scs_custom_theme
git switch -c <topic>
```

| You change | Visible |
|---|---|
| Twig templates, existing CSS | on the next page load (Twig debug on, no Twig or render cache) |
| SCSS in `assets/scss/` | a few seconds later: `dev-manager--theme--watch` rebuilds `assets/css/styles.css` on every save. A compile error shows as a message at the top of the page instead of the styles |
| new templates, a new library, `*.theme` hooks, `*.info.yml` | after clearing the caches: *Configuration → Performance → Clear all caches* (`/admin/config/development/performance`) |

The structure of the theme (regions, block layout, where the Manager styles live) is in its `README.md`. The module clone next to it (`…/modules/custom/soda_scs_manager`) is there to read its templates and classes; it ships no CSS.

**Commit and push.** Commit the SCSS and the built `assets/css/styles.css` together. Prime holds no key: connect with `ssh -A` and push over SSH, or fetch the branch to your own machine and push from there. A branch on GitHub goes through a pull request into `main`.

**Into production.** Nothing from the dev-manager reaches the production Manager by itself. A merged change in the theme's `main` gets there with the next SCS Manager image release and `/prime-deploy` ([Dev to Prime](../maintenance/dev-to-prime.md)).

**What you cannot break.** The dev-manager has its own database and no credentials for any service: creating an application, a project or a user there touches neither the production Manager nor JupyterHub, WebProtégé, the triplestore or Drive. If its site breaks, an admin rebuilds it with `dev-manager.bash down` and `up` (your clones stay).

