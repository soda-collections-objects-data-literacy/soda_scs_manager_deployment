# dev-manager (frontend development)

The dev-manager is a second SCS Manager on a dev host for theme and frontend work. It shows every page of the Manager, but it creates nothing in JupyterHub, WebProtégé, the triplestore, MariaDB or Drive.

**Dev hosts only, never Prime.**

## What it is

`00_custom_configs/dev-manager/docker-compose.yml`, Compose project `dev-manager`, outside `COMPOSE_FILE`:

- `dev-manager--drupal--app` from the development image of `scs-manager-image`, with its own `dev-manager--mariadb--db` and `dev-manager--redis--cache` and its own volumes.
- Database and Redis are on the project network `dev-manager` only. Drupal also joins `reverse-proxy` for one Traefik route: `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`.
- No service credentials. From the root `.env` the script reads only `SCS_SUBDOMAIN`, `SCS_BASE_DOMAIN`, `SCS_MANAGER_IMAGE_VERSION` and `SCS_MANAGER_DEV_UID`/`SCS_MANAGER_DEV_GID`.
- Module and theme are the host clones under `scs-manager-stack/volumes/drupal-root/web/` when both exist (the same ones the main Manager binds in development); otherwise the image's code.
- The module `fake_soda_scs_manager` (part of the SCS Manager project) answers the service calls with canned data. The script enables it when the code ships it. Without it, creating an application fails: the instance has no credentials, so it reaches no service.
- Login with local Drupal accounts; there is no Keycloak.

## Use

```bash
01_scripts/dev-manager/dev-manager.bash up             # create or start; the first start installs the site (several minutes)
01_scripts/dev-manager/dev-manager.bash drush cr       # drush in the dev-manager
01_scripts/dev-manager/dev-manager.bash logs           # follow the logs
01_scripts/dev-manager/dev-manager.bash down           # remove it with its database and volumes
```

The first `up` writes `dev-manager.env` in the deployment root (git-ignored) with generated passwords. Log in as `admin` with `DEV_MANAGER_ADMIN_PASSWORD` from that file. `down` keeps the file, so the next `up` uses the same password.

Theme and module edits on the host show up after `drush cr`.

## Host name

- With the [local development profile](local-development.md) the wildcard certificate covers `dev-manager.scs.test`; add the name to `/etc/hosts` of the machine you browse from, next to the other `*.scs.test` names.
- On a dev host with public names, Traefik asks Let's Encrypt for `dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`, which needs a DNS record for it.
