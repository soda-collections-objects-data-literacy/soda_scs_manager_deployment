# dev-manager (Frontend-Entwicklung)

Der dev-manager ist ein zweiter SCS Manager für die Arbeit an Theme und Frontend, auf einem Dev-Host oder auf Prime neben dem produktiven Manager. Er zeigt jede Seite des Managers, legt aber nichts in JupyterHub, WebProtégé, dem Triplestore, MariaDB oder Drive an.

## Was er ist

`00_custom_configs/dev-manager/docker-compose.yml`, Compose-Projekt `dev-manager`, außerhalb von `COMPOSE_FILE`:

- `dev-manager--drupal--app` aus dem Development-Image von `scs-manager-image`, mit eigener `dev-manager--mariadb--db`, eigenem `dev-manager--redis--cache` und eigenen Volumes.
- Datenbank und Redis hängen nur am Projektnetz `dev-manager`. Drupal hängt zusätzlich an `reverse-proxy`, für eine einzige Traefik-Route: `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`.
- Keine Zugangsdaten für Dienste. Aus dem `.env` im Root liest das Skript nur `SCS_SUBDOMAIN`, `SCS_BASE_DOMAIN`, `SCS_MANAGER_IMAGE_VERSION`, `SCS_MANAGER_DEV_UID`/`SCS_MANAGER_DEV_GID`, `KC_REALM` und `KC_ADMIN_GROUPS`.
- Modul und Theme sind Host-Klone, wenn beide existieren: auf einem Dev-Host standardmäßig die unter `scs-manager-stack/volumes/drupal-root/web/` (dieselben, die der Haupt-Manager in der Entwicklung einbindet), auf Prime eigene Klone in `DEV_MANAGER_MODULE_DIR`/`DEV_MANAGER_THEME_DIR`; sonst der Code aus dem Image.
- Das Modul `fake_soda_scs_manager` (Teil des SCS-Manager-Projekts) beantwortet die Dienstaufrufe mit festen Testdaten. Das Skript aktiviert es, wenn der Code es mitbringt. Ohne das Modul schlägt das Anlegen einer Anwendung fehl: Die Instanz hat keine Zugangsdaten und erreicht deshalb keinen Dienst.
- Anmeldung mit lokalen Drupal-Konten. Auf Prime kommt davor ein Keycloak-Login (siehe unten).

## Bedienung

```bash
01_scripts/dev-manager/dev-manager.bash up             # anlegen oder starten; der erste Start installiert die Site (einige Minuten)
01_scripts/dev-manager/dev-manager.bash drush cr       # drush im dev-manager
01_scripts/dev-manager/dev-manager.bash logs           # Logs verfolgen
01_scripts/dev-manager/dev-manager.bash down           # samt Datenbank und Volumes entfernen
```

Das erste `up` schreibt `dev-manager.env` in den Root des Deployments (git-ignoriert), mit erzeugten Passwörtern. Anmeldung als `admin` mit `DEV_MANAGER_ADMIN_PASSWORD` aus dieser Datei. `down` lässt die Datei stehen, das nächste `up` nutzt also dasselbe Passwort.

Änderungen an Templates und CSS sind beim nächsten Seitenaufruf sichtbar: `up` schaltet Drupals Entwicklungseinstellungen ein (Twig-Debug, kein Twig- und kein Render-Cache). Neue Templates, Hooks, Libraries oder Routen brauchen weiter `drush cr`.

## Hostname

- Mit dem [Profil für die lokale Entwicklung](local-development.md) deckt das Wildcard-Zertifikat `dev-manager.scs.test` ab; den Namen in `/etc/hosts` des Rechners eintragen, auf dem der Browser läuft, neben die übrigen `*.scs.test`-Namen.
- Auf einem Dev-Host mit öffentlichen Namen fragt Traefik Let's Encrypt nach `dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`; dafür braucht es einen DNS-Eintrag. Ein öffentlicher Name braucht den Keycloak-Login (wie auf Prime) oder `DEV_MANAGER_ALLOW_NO_LOGIN=1` in `dev-manager.env`, wenn der Host von außen nicht erreichbar ist; sonst bricht `up` ab.

## Auf Prime

Auf Prime läuft der dev-manager neben dem produktiven Manager. Mit ihm teilt er nur Traefik und das Netz `reverse-proxy`; Datenbank, Redis, Volumes und Code sind seine eigenen. Zwei Dinge sind anders als auf einem Dev-Host:

- **Zuerst ein Keycloak-Login.** `dev-manager--auth--proxy` (oauth2-proxy, dasselbe Muster wie bei der technischen Doku) schützt die Route: Nur Konten mit einer der Realm-Rollen aus `DEV_MANAGER_ALLOWED_ROLES` (Standard `KC_ADMIN_GROUPS`) kommen durch, danach fragt Drupal nach seinem eigenen Login. Das Skript nimmt ihn dazu, wenn `DEV_MANAGER_OIDC_CLIENT_SECRET` in `dev-manager.env` steht. Ohne ihn startet `up` nur auf einem lokalen Namen (`.test`, `.localhost`) oder mit `DEV_MANAGER_ALLOW_NO_LOGIN=1`; ein öffentlicher Name läuft also nie ohne Login.
- **Eigene Klone.** Der produktive Manager läuft mit dem Code aus dem Image. Der dev-manager bindet eigene Klone von Theme und Modul ein, die die Entwicklerinnen und Entwickler über den Tunnel bearbeiten.

Er gehört nicht zu `COMPOSE_FILE`, und `/prime-deploy` fasst ihn nicht an; man startet und entfernt ihn von Hand. Kein neuer Port: Traefik liefert ihn auf 443 aus, die Host-Firewall bleibt, wie sie ist.

Einmal einrichten, auf Prime:

1. **Klone und Gruppe.** Eine Gruppe für alle, die den Code bearbeiten; Dateien, die der Container schreibt, bekommen dieselbe Gruppe:

    ```bash
    sudo groupadd --force scs-frontend
    sudo usermod -aG scs-frontend <user>          # jede Entwicklerin, jeder Entwickler; wirkt ab der nächsten Anmeldung
    sudo install -d -g scs-frontend -m 2775 /srv/dev-manager
    sudo git clone https://github.com/soda-collections-objects-data-literacy/scs_custom_theme.git /srv/dev-manager/scs_custom_theme
    sudo git clone --branch 4.x https://git.drupalcode.org/project/soda_scs_manager.git /srv/dev-manager/soda_scs_manager
    for d in /srv/dev-manager/*/; do sudo git -C "$d" config core.sharedRepository group; done
    sudo chgrp -R scs-frontend /srv/dev-manager && sudo chmod -R g+rwX /srv/dev-manager
    sudo find /srv/dev-manager -type d -exec chmod g+s {} +
    # Die Klone gehören root; ohne das lehnt git sie als "dubious ownership" ab.
    sudo git config --system --add safe.directory '/srv/dev-manager/*'
    getent group scs-frontend                      # die Gruppen-ID für DEV_MANAGER_DEV_GID
    ```

    Pushen von Prime: Auf Prime liegt kein Schlüssel. Mit Agent-Weiterleitung verbinden (`ssh -A`) und über SSH pushen, oder vom eigenen Rechner aus pushen.

2. **Keycloak-Client** im Realm `KC_REALM` (Clients → Create client), wie der Client der technischen Doku: Typ OpenID Connect, Client ID `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`, Client Authentication an, nur Standard Flow, Valid Redirect URI `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>/oauth2/callback`, Web Origin `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`. Das Secret unter Credentials kopieren. Dann eine Realm-Rolle `dev-manager` anlegen (Realm roles → Create role) und den Entwicklerinnen und Entwicklern zuweisen: So kommen sie ohne die Admin-Rolle in den dev-manager, die sie sonst auch zu Administratoren im Manager und in Drive machen würde.

3. **`dev-manager.env`** im Root des Deployments. `01_scripts/dev-manager/dev-manager.bash up` schreibt die Datei mit Passwörtern und bricht auf Prime ab, weil das Secret fehlt. Dann eintragen:

    ```
    DEV_MANAGER_OIDC_CLIENT_SECRET=<Secret aus Schritt 2>
    DEV_MANAGER_MODULE_DIR=/srv/dev-manager/soda_scs_manager
    DEV_MANAGER_THEME_DIR=/srv/dev-manager/scs_custom_theme
    DEV_MANAGER_DEV_GID=<ID von scs-frontend>
    DEV_MANAGER_ALLOWED_ROLES=dev-manager,<KC_ADMIN_GROUPS>
    ```

    Die Datei enthält Passwörter und das Client-Secret: Modus 600, nie ins Git.

4. Noch einmal `01_scripts/dev-manager/dev-manager.bash up`. Im privaten Browserfenster testen: `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>` leitet zuerst zu Keycloak; ein Konto ohne eine der erlaubten Rollen wird abgewiesen.

Das Skript, auch `drush cr`, braucht auf Prime Docker-Rechte (Gruppe `docker`, das kommt root gleich). Zum Bearbeiten der Klone reicht die Gruppe `scs-frontend`; Änderungen an Templates und CSS sind ohne `drush cr` sichtbar.

