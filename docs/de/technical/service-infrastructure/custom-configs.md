# Katalog der eigenen Configs

Die standortspezifischen Overlays liegen in `00_custom_configs/`. Sie sind **kein** Submodul-Inhalt: sie passen jeden Stack an diese Installation an (Traefik-Hosts, gemeinsame MariaDB, SSO, Drupal-Schnipsel, Patches).

Dazu: [Infrastrukturinventar](inventory.md), [Skriptkatalog](scripts.md), [Architektur — wo Configs liegen](architecture-overview.md#5-where-configs-live).

## Muster

| Art | Üblicher Pfad | Wie es in den Container kommt |
|-----|---------------|-------------------------------|
| Compose-Override | `00_custom_configs/<stack>/docker/docker-compose.override.yml` | In `COMPOSE_FILE` gelistet, oder von `start.sh` / `update-stack` nach `<stack>/` kopiert |
| Vorlagen | `*.tpl` | `envsubst` / Pre-install → erzeugte Datei im Stack-Verzeichnis |
| Drupal-PHP-Schnipsel | `scs-manager-stack/drupal/*.settings.php` | `require` aus Drupals `settings.php` / gemountetes `custom_configs` |
| nginx- / App-Configs | `docs/nginx.conf`, Voyager-Vorlage, phpMyAdmin-PHP | Volume-Mounts im Compose |
| Patches | `webprotege/patches/` | Im WebProtégé-Build-Baum angewendet |

Overrides nutzen `${SCS_ROOT_PATH}/…` für Host-Binds und oft `volumes: !override` / `networks: !override` / `ports: !reset []`, damit Pfade vom Repo-Root aus aufgehen und Traefik HTTP besitzt.

---

## Je Verzeichnis

### `docs/`

| Datei | Wirkung |
|-------|---------|
| `nginx.conf` | nginx für `core--docs--app`, liefert `./site` aus |

### `jupyterhub/docker/`

| Datei | Wirkung |
|-------|---------|
| `docker-compose.override.yml` | Containernamen, Traefik, Nextcloud-Mount-Bind, Netze/Aliase |

### `keycloak/`

| Datei | Wirkung |
|-------|---------|
| `docker/docker-compose.override.yml` | Traefik, gemeinsame MariaDB, `keycloak--keycloak--app` |
| `templates/realm/scs-realm.json.tpl` | Realm, Clients, Gruppen und Plattform-Admin `scs_manager` → `keycloak/import/${KC_REALM}.json` (Pre-install) |

### `open_gdb/docker/`

| Datei | Wirkung |
|-------|---------|
| `docker-compose.override.yml` | Namen `opengdb--*`, alte Aliase (`scs--rdf4j`, `scs--authproxy`, …), Netze |

### `phpmyadmin/`

| Datei | Wirkung |
|-------|---------|
| `docker/docker-compose.override.yml` | Mountet die Signon-Configs in `dbms--phpmyadmin--app` |
| `configs/config.user.inc.php`, `signon.php`, `signon-script.php` | Keycloak-Forward-Auth-Anmeldung für phpMyAdmin |

### `scs-health/docker/`

| Datei | Wirkung |
|-------|---------|
| `docker-compose.override.yml` | Traefik-Host, Build-Args, Alias `scs--health` |

### `scs-manager-stack/`

| Datei | Wirkung |
|-------|---------|
| `docker/docker-compose.override.yml` | Kanonisches Manager-Override (Traefik, gemeinsame DB, Redis, Mounts, Snapshots). Auf Prime nach `scs-manager-stack/docker-compose.override.yml` kopiert |
| `docker/docker-compose.development.yml` | Nur Dev: Bind-Mounts für Custom-Modul, Theme und Sites |
| `drupal/reverse-proxy.settings.php` | Drupal-Reverse-Proxy / Trusted Headers |
| `drupal/file-private-path.settings.php` | `$settings['file_private_path'] = '/var/scs-manager'` für Snapshots |
| `01_scripts/scs-manager-stack/apply-openid-settings.bash` (nicht in diesem Ordner) | OpenID-Connect-Verhalten, einmalig nach `openid_connect.settings` geschrieben |
| `drupal/logging.settings.php` | Drupal-Logging-Overrides |
| `openid/openid_connect.client.scs_sso.yml.tpl` | → `scs-manager-stack/custom_configs/openid_connect.client.scs_sso.yml` (Pre-install) |

Siehe auch [Private Dateien](configs/private-files.md) für die privaten Pfade von WissKI und Manager.

### `scs-nextcloud-stack/docker/`

| Datei | Wirkung |
|-------|---------|
| `docker-compose.override.yml` | Namen, Hooks, Skeleton, Mounts der Integration-App, Traefik-Aliase, ODS-Timeouts |

### `scs-project-website-stack/docker/`

| Datei | Wirkung |
|-------|---------|
| `docker-compose.override.yml` | Volumes und Netze der Website — nur wenn der Website-Stack in `COMPOSE_FILE` steht |

### `voyager/`

| Datei | Wirkung |
|-------|---------|
| `docker/docker-compose.override.yml` + `Dockerfile` | Statisches nginx-Image aus den Quellen in `scs-voyager/` |
| `nginx/default.conf.template` | Voyager-nginx-vhost-Vorlage |

### `webprotege/`

| Datei | Wirkung |
|-------|---------|
| `docker/docker-compose.override.yml` | Traefik/Netze; Image `webprotege:scs`; Mongo-Aliase |
| `patches/` | Abweichungen vom Upstream (OIDC-SSO, Projekt-REST-API, Docker-Build) — siehe `patches/README.md` |

### `local-tls/docker/`

| Datei | Wirkung |
|-------|---------|
| `docker-compose.local-tls.yml` | Profil für die lokale Entwicklung, zuletzt an `COMPOSE_FILE` anhängen: Traefik mit dem Zertifikat aus `local-tls/` statt ACME, Traefik-Aliase für die öffentlichen Hostnamen und die lokale CA in den Containern, die andere Dienste per HTTPS aufrufen (CA-Bundle; Truststores für WebProtégé und Keycloak). Braucht vorher `01_scripts/global/local-tls.bash` — siehe [Local development](../initial-setup/local-development.md) |

### `default-page/`

| Datei | Wirkung |
|-------|---------|
| `index.html`, `nginx.conf` | Alte statische Startseite; die Weiterleitung der nackten Domain liegt jetzt in Traefik-Labels an der Core-Kante. Nur behalten, wenn noch ein eigener Default-Page-Dienst läuft. |

---

## Erzeugt gegen Quelle

| Erzeugtes Artefakt | Erzeugt von | Nicht von Hand ändern |
|--------------------|-------------|------------------------|
| `keycloak/import/${KC_REALM}.json` | Keycloak-Pre-install | Pre-install erneut / die `.tpl` ändern |
| `scs-manager-stack/custom_configs/openid_connect.client.scs_sso.yml` | Manager-Pre-install | Die `.tpl` ändern |
| `./site/` | `build-docs.bash` | `docs/` ändern und neu bauen |

Secrets und Werte eines Hosts bleiben in `.env` (aus `example-env`), nie als ausgefüllte Werte in den committeten Vorlagen.
