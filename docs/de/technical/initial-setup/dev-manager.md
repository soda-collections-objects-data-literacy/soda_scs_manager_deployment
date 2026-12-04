# dev-manager (Frontend-Entwicklung)

Der dev-manager ist ein zweiter SCS Manager für die Arbeit an Theme und Frontend, auf einem Dev-Host oder auf Prime neben dem produktiven Manager. Er zeigt jede Seite des Managers, legt aber nichts in JupyterHub, WebProtégé, dem Triplestore, MariaDB oder Drive an.

## Was er ist

`00_custom_configs/dev-manager/docker-compose.yml`, Compose-Projekt `dev-manager`, außerhalb von `COMPOSE_FILE`:

- `dev-manager--drupal--app` aus dem Development-Image von `scs-manager-image`, mit eigener `dev-manager--mariadb--db`, eigenem `dev-manager--redis--cache` und eigenen Volumes.
- Datenbank und Redis hängen nur am Projektnetz `dev-manager`. Drupal hängt zusätzlich an `reverse-proxy`, für eine einzige Traefik-Route: `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`.
- Keine Zugangsdaten für Dienste. Aus dem `.env` im Root liest das Skript nur `SCS_SUBDOMAIN`, `SCS_BASE_DOMAIN`, `SCS_MANAGER_IMAGE_VERSION`, `SCS_MANAGER_DEV_UID`/`SCS_MANAGER_DEV_GID`, `KC_REALM` und `KC_ADMIN_GROUPS`.
- Modul und Theme sind Host-Klone, wenn beide existieren: standardmäßig `scs-manager-stack/volumes/drupal-root/web/modules/custom/soda_scs_manager` und `…/themes/custom/scs_custom_theme` im Deployment-Repo, eigene Git-Repos (keine Submodule), die das Repo ignoriert (`volumes/`). Auf einem Dev-Host bindet der Haupt-Manager in der Entwicklung dieselben Klone ein; auf Prime läuft er mit dem Code aus dem Image und bindet dort nichts ein. `DEV_MANAGER_MODULE_DIR`/`DEV_MANAGER_THEME_DIR` in `dev-manager.env` nur für andere Pfade. Ohne die Klone der Code aus dem Image.
- Mit den Klonen baut `dev-manager--theme--watch` (Node) das CSS des Themes bei jedem Speichern aus dem SCSS neu, mit derselben Ausgabe wie `npm run build`.
- Das Modul `fake_soda_scs_manager` (Teil des SCS-Manager-Projekts) beantwortet die Dienstaufrufe mit festen Testdaten. Das Skript aktiviert es, wenn der Code es mitbringt. Ohne das Modul schlägt das Anlegen einer Anwendung fehl: Die Instanz hat keine Zugangsdaten und erreicht deshalb keinen Dienst.
  - Es setzt alle Dienst-Einstellungen auf Hosts unter `fake.invalid` und beantwortet diese Aufrufe in Drupal selbst: Keycloak, Nextcloud (Drive und Team Folders), den Drive-Mounter, den RDF4J-Triplestore hinter OpenGDB, WebProtégé, Portainer (Stacks und Container), JupyterHub, die WissKI-Instanzen und die SQL-Datenbanken. Keine Anfrage verlässt die Instanz; ein Aufruf ohne Fake scheitert mit HTTP 503 und dem Log-Eintrag `No fake for …`.
  - Die angelegten Anwendungen gibt es nur im Zustand der Instanz: Projekte, Anwendungen, Health-Checks und Löschen funktionieren, aber dahinter steht kein echtes WissKI, Notebook und keine Datenbank.
  - Es lässt sich nur installieren, wo `FAKE_SODA_SCS_MANAGER_ALLOWED=1` gesetzt ist. Das `docker-compose.yml` des dev-managers setzt das, dazu Platzhalter für die Mounter- und JupyterHub-Variablen und ein tmpfs unter `/mnt/nextcloud-mounts`. Ein produktiver Manager hat die Variable nie.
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
- **Klone im Deployment-Repo.** Der produktive Manager läuft mit dem Code aus dem Image und bindet nichts aus `scs-manager-stack/volumes/` ein. Der dev-manager bindet die Klone von Theme und Modul an den Standardpfaden im Deployment-Repo ein, die die Entwicklerinnen und Entwickler über den Tunnel bearbeiten; ein IDE-Fenster auf dem Deployment-Repo zeigt sie.

Er gehört nicht zu `COMPOSE_FILE`, und `/prime-deploy` fasst ihn nicht an; man startet und entfernt ihn von Hand. Kein neuer Port: Traefik liefert ihn auf 443 aus, die Host-Firewall bleibt, wie sie ist.

Einmal einrichten, auf Prime:

1. **Klone und Gruppe.** Die Klone kommen an die Standardpfade im Deployment-Repo. Eine Gruppe für alle, die den Code bearbeiten; Dateien, die der Container in die Klone schreibt, bekommen dieselbe Gruppe:

    ```bash
    sudo groupadd --force scs-frontend
    sudo usermod -aG scs-frontend <user>          # jede Entwicklerin, jeder Entwickler; wirkt ab der nächsten Anmeldung
    cd <Deployment-Root>
    M=scs-manager-stack/volumes/drupal-root/web/modules/custom/soda_scs_manager
    T=scs-manager-stack/volumes/drupal-root/web/themes/custom/scs_custom_theme
    sudo install -d "$(dirname "$M")" "$(dirname "$T")"
    sudo git clone --branch 4.x https://git.drupalcode.org/project/soda_scs_manager.git "$M"
    sudo git clone --branch main https://github.com/soda-collections-objects-data-literacy/scs_custom_theme.git "$T"
    for d in "$M" "$T"; do
      sudo git -C "$d" config core.sharedRepository group
      sudo chgrp -R scs-frontend "$d" && sudo chmod -R g+rwX "$d"
      sudo find "$d" -type d -exec chmod g+s {} +
      # Die Klone gehören root; ohne das lehnt git sie als "dubious ownership" ab.
      p="$(realpath "$d")"
      git config --system --get-all safe.directory | grep -qxF "$p" || sudo git config --system --add safe.directory "$p"
    done
    git status --short                             # die Klone erscheinen nicht: volumes/ ist ignoriert
    getent group scs-frontend                      # die Gruppen-ID für DEV_MANAGER_DEV_GID
    ```

    Die Entwicklerinnen und Entwickler müssen das Deployment-Repo lesen können, um es in der IDE zu öffnen (`namei -l <Deployment-Root>` zeigt die Rechte entlang des Pfads); `.env` und `dev-manager.env` bleiben Modus 600.

    Pushen von Prime: Auf Prime liegt kein Schlüssel. Mit Agent-Weiterleitung verbinden (`ssh -A`) und über SSH pushen, oder vom eigenen Rechner aus pushen.

2. **Keycloak-Client** im Realm `KC_REALM` (Clients → Create client), wie der Client der technischen Doku: Typ OpenID Connect, Client ID `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`, Client Authentication an, nur Standard Flow, Valid Redirect URI `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>/oauth2/callback`, Web Origin `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`. Das Secret unter Credentials kopieren. Dann eine Realm-Rolle `dev-manager` anlegen (Realm roles → Create role) und den Entwicklerinnen und Entwicklern zuweisen: So kommen sie ohne die Admin-Rolle in den dev-manager, die sie sonst auch zu Administratoren im Manager und in Drive machen würde.

3. **`dev-manager.env`** im Root des Deployments. `01_scripts/dev-manager/dev-manager.bash up` schreibt die Datei mit Passwörtern und bricht auf Prime ab, weil das Secret fehlt. Dann eintragen:

    ```
    DEV_MANAGER_OIDC_CLIENT_SECRET=<Secret aus Schritt 2>
    DEV_MANAGER_DEV_GID=<ID von scs-frontend>
    DEV_MANAGER_ALLOWED_ROLES=dev-manager,<KC_ADMIN_GROUPS>
    ```

    `DEV_MANAGER_MODULE_DIR` und `DEV_MANAGER_THEME_DIR` bleiben leer: Das Skript nimmt die Klone aus Schritt 1. Die Datei enthält Passwörter und das Client-Secret: Modus 600, nie ins Git.

4. Noch einmal `01_scripts/dev-manager/dev-manager.bash up`. Im privaten Browserfenster testen: `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>` leitet zuerst zu Keycloak; ein Konto ohne eine der erlaubten Rollen wird abgewiesen.

Das Skript, auch `drush cr`, braucht auf Prime Docker-Rechte (Gruppe `docker`, das kommt root gleich). Entwicklerinnen und Entwickler brauchen sie nicht: siehe den nächsten Abschnitt.

## Frontend-Arbeit

So arbeitet eine Entwicklerin oder ein Entwickler im dev-manager auf Prime am Theme. Nötig sind nur die Gruppe `scs-frontend`, ein Keycloak-Konto mit der Rolle `dev-manager` und der Drupal-Login des dev-managers; keine Docker-Rechte, kein `sudo`.

**Zugang.** Eine Admin-Person richtet einen WireGuard-Peer und ein SSH-Konto in der Gruppe `scs-frontend` ein ([Zugang per WireGuard](../maintenance/dev-to-prime.md#zugang-per-wireguard)), vergibt die Keycloak-Rolle `dev-manager` und gibt das Drupal-Passwort des dev-managers weiter (`DEV_MANAGER_ADMIN_PASSWORD` in `dev-manager.env`, Benutzer `admin`). Tunnel aufbauen, dann `https://dev-manager.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>` öffnen: zuerst Keycloak, dann der Drupal-Login.

**Bearbeiten.** Das Deployment-Repo über SSH öffnen, etwa mit VS Code *Remote - SSH* auf dem Prime-Host. Das Theme liegt darin unter `scs-manager-stack/volumes/drupal-root/web/themes/custom/scs_custom_theme`: ein eigenes Git-Repo, vom Deployment-Repo ignoriert, seine Änderungen erscheinen also nie im Git-Status des Deployments. Die Quellcodeverwaltung von VS Code erkennt das Theme-Repo, sobald eine Datei daraus offen ist; im Terminal git im Klon aufrufen. Auf einem Branch arbeiten:

```bash
cd scs-manager-stack/volumes/drupal-root/web/themes/custom/scs_custom_theme
git switch -c <thema>
```

| Was sich ändert | Sichtbar |
|---|---|
| Twig-Templates, vorhandenes CSS | beim nächsten Seitenaufruf (Twig-Debug an, kein Twig- und kein Render-Cache) |
| SCSS in `assets/scss/` | ein paar Sekunden später: `dev-manager--theme--watch` baut `assets/css/styles.css` bei jedem Speichern neu. Ein Übersetzungsfehler erscheint als Meldung oben auf der Seite statt der Styles |
| neue Templates, eine neue Library, Hooks in `*.theme`, `*.info.yml` | nach dem Leeren der Caches: *Konfiguration → Leistung → Alle Caches leeren* (`/admin/config/development/performance`) |

Den Aufbau des Themes (Regionen, Blocklayout, wo die Manager-Styles liegen) beschreibt seine `README.md`. Der Modul-Klon daneben (`…/modules/custom/soda_scs_manager`) dient zum Nachlesen seiner Templates und Klassen; das Modul bringt kein CSS mit.

**Committen und pushen.** SCSS und das gebaute `assets/css/styles.css` zusammen committen. Auf Prime liegt kein Schlüssel: mit `ssh -A` verbinden und über SSH pushen, oder den Branch auf den eigenen Rechner holen und von dort pushen. Ein Branch auf GitHub kommt über einen Pull Request nach `main`.

**In die Produktion.** Aus dem dev-manager gelangt nichts von selbst in den produktiven Manager. Eine Änderung, die im `main` des Themes gemergt ist, kommt mit dem nächsten Release des SCS-Manager-Images und `/prime-deploy` dorthin ([Änderungen von Dev auf Prime bringen](../maintenance/dev-to-prime.md)).

**Was nicht kaputtgehen kann.** Der dev-manager hat eine eigene Datenbank und keine Zugangsdaten für irgendeinen Dienst: Eine Anwendung, ein Projekt oder ein Konto, das dort angelegt wird, berührt weder den produktiven Manager noch JupyterHub, WebProtégé, den Triplestore oder Drive. Geht die Site kaputt, setzt eine Admin-Person sie mit `dev-manager.bash down` und `up` neu auf (die Klone bleiben).

