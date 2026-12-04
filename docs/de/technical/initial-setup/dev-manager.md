# dev-manager (Frontend-Entwicklung)

Der dev-manager ist ein zweiter SCS Manager auf einem Dev-Host für die Arbeit an Theme und Frontend. Er zeigt jede Seite des Managers, legt aber nichts in JupyterHub, WebProtégé, dem Triplestore, MariaDB oder Drive an.

**Nur auf Dev-Hosts, nie auf Prime.**

## Was er ist

`00_custom_configs/dev-manager/docker-compose.yml`, Compose-Projekt `dev-manager`, außerhalb von `COMPOSE_FILE`:

- `dev-manager--drupal--app` aus dem Development-Image von `scs-manager-image`, mit eigener `dev-manager--mariadb--db`, eigenem `dev-manager--redis--cache` und eigenen Volumes.
- Datenbank und Redis hängen nur am Projektnetz `dev-manager`. Drupal hängt zusätzlich an `reverse-proxy`, für eine einzige Traefik-Route: `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`.
- Keine Zugangsdaten für Dienste. Aus dem `.env` im Root liest das Skript nur `SCS_SUBDOMAIN`, `SCS_BASE_DOMAIN`, `SCS_MANAGER_IMAGE_VERSION` und `SCS_MANAGER_DEV_UID`/`SCS_MANAGER_DEV_GID`.
- Modul und Theme sind die Host-Klone unter `scs-manager-stack/volumes/drupal-root/web/`, wenn beide existieren (dieselben, die der Haupt-Manager in der Entwicklung einbindet); sonst der Code aus dem Image.
- Das Modul `fake_soda_scs_manager` (Teil des SCS-Manager-Projekts) beantwortet die Dienstaufrufe mit festen Testdaten. Das Skript aktiviert es, wenn der Code es mitbringt. Ohne das Modul schlägt das Anlegen einer Anwendung fehl: Die Instanz hat keine Zugangsdaten und erreicht deshalb keinen Dienst.
- Anmeldung mit lokalen Drupal-Konten; Keycloak gibt es hier nicht.

## Bedienung

```bash
01_scripts/dev-manager/dev-manager.bash up             # anlegen oder starten; der erste Start installiert die Site (einige Minuten)
01_scripts/dev-manager/dev-manager.bash drush cr       # drush im dev-manager
01_scripts/dev-manager/dev-manager.bash logs           # Logs verfolgen
01_scripts/dev-manager/dev-manager.bash down           # samt Datenbank und Volumes entfernen
```

Das erste `up` schreibt `dev-manager.env` in den Root des Deployments (git-ignoriert), mit erzeugten Passwörtern. Anmeldung als `admin` mit `DEV_MANAGER_ADMIN_PASSWORD` aus dieser Datei. `down` lässt die Datei stehen, das nächste `up` nutzt also dasselbe Passwort.

Änderungen an Theme und Modul auf dem Host sind nach `drush cr` sichtbar.

## Hostname

- Mit dem [Profil für die lokale Entwicklung](local-development.md) deckt das Wildcard-Zertifikat `dev-manager.scs.test` ab; den Namen in `/etc/hosts` des Rechners eintragen, auf dem der Browser läuft, neben die übrigen `*.scs.test`-Namen.
- Auf einem Dev-Host mit öffentlichen Namen fragt Traefik Let's Encrypt nach `dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`; dafür braucht es einen DNS-Eintrag.
