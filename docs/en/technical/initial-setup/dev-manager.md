# dev-manager (frontend development)

The dev-manager is a second SCS Manager for theme and frontend work, on a dev host or on Prime next to the production Manager. It shows every page of the Manager, but it creates nothing in JupyterHub, WebProtégé, the triplestore, MariaDB or Drive.

## What it is

`00_custom_configs/dev-manager/docker-compose.yml`, Compose project `dev-manager`, outside `COMPOSE_FILE`:

- `dev-manager--drupal--app` from the development image of `scs-manager-image`, with its own `dev-manager--mariadb--db` and `dev-manager--redis--cache` and its own volumes.
- Database and Redis are on the project network `dev-manager` only. Drupal also joins `reverse-proxy` for one Traefik route: `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`.
- No service credentials. From the root `.env` the script reads only `SCS_SUBDOMAIN`, `SCS_BASE_DOMAIN`, `SCS_MANAGER_IMAGE_VERSION`, `SCS_MANAGER_DEV_UID`/`SCS_MANAGER_DEV_GID`, `KC_REALM` and `KC_ADMIN_GROUPS`.
- Module and theme are host clones when both exist: on a dev host by default the ones under `scs-manager-stack/volumes/drupal-root/web/` (the same ones the main Manager binds in development), on Prime the separate clones in `DEV_MANAGER_MODULE_DIR`/`DEV_MANAGER_THEME_DIR`; otherwise the image's code.
- The module `fake_soda_scs_manager` (part of the SCS Manager project) answers the service calls with canned data. The script enables it when the code ships it. Without it, creating an application fails: the instance has no credentials, so it reaches no service.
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
- **Separate clones.** The production Manager runs the image's code. The dev-manager binds its own clones of theme and module, which the developers edit over the tunnel.

It is not part of `COMPOSE_FILE` and not touched by `/prime-deploy`; start and remove it by hand. No new port: Traefik serves it on 443, so the host firewall stays as it is.

Set up once, on Prime:

1. **Clones and group.** One group for everybody who edits the code; files the container writes get the same group:

    ```bash
    sudo groupadd --force scs-frontend
    sudo usermod -aG scs-frontend <user>          # each developer; takes effect at their next login
    sudo install -d -g scs-frontend -m 2775 /srv/dev-manager
    sudo git clone https://github.com/soda-collections-objects-data-literacy/scs_custom_theme.git /srv/dev-manager/scs_custom_theme
    sudo git clone --branch 4.x https://git.drupalcode.org/project/soda_scs_manager.git /srv/dev-manager/soda_scs_manager
    for d in /srv/dev-manager/*/; do sudo git -C "$d" config core.sharedRepository group; done
    sudo chgrp -R scs-frontend /srv/dev-manager && sudo chmod -R g+rwX /srv/dev-manager
    sudo find /srv/dev-manager -type d -exec chmod g+s {} +
    # The clones belong to root; without this git refuses them as "dubious ownership".
    sudo git config --system --add safe.directory '/srv/dev-manager/*'
    getent group scs-frontend                      # the group id for DEV_MANAGER_DEV_GID
    ```

    Pushing from Prime: no key lies on Prime. Connect with agent forwarding (`ssh -A`) and push over SSH, or push from your own machine.

2. **Keycloak client** in the realm `KC_REALM` (Clients → Create client), the same as the client of the technical docs: type OpenID Connect, Client ID `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`, client authentication on, standard flow only, valid redirect URI `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>/oauth2/callback`, web origin `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`. Copy the secret from Credentials. Then a realm role `dev-manager` (Realm roles → Create role), assigned to the developers: they get into the dev-manager without the admin role, which would also make them administrators of the Manager and of Drive.

3. **`dev-manager.env`** in the deployment root. `01_scripts/dev-manager/dev-manager.bash up` writes it with passwords and stops on Prime, because the secret is missing. Then set:

    ```
    DEV_MANAGER_OIDC_CLIENT_SECRET=<secret from step 2>
    DEV_MANAGER_MODULE_DIR=/srv/dev-manager/soda_scs_manager
    DEV_MANAGER_THEME_DIR=/srv/dev-manager/scs_custom_theme
    DEV_MANAGER_DEV_GID=<id of scs-frontend>
    DEV_MANAGER_ALLOWED_ROLES=dev-manager,<KC_ADMIN_GROUPS>
    ```

    The file holds passwords and the client secret: mode 600, never in git.

4. `01_scripts/dev-manager/dev-manager.bash up` again. Test in a private browser window: `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>` first sends you to Keycloak; an account without one of the allowed roles is refused.

Running the script, including `drush cr`, needs Docker rights on Prime (the `docker` group, which amounts to root). Editing the clones needs only the group `scs-frontend`; template and CSS edits show without `drush cr`.

