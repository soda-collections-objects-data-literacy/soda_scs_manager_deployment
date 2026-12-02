# Checkliste nach der Einrichtung

> **Schnellprüfung:** `scs-drush scs:check --problems` (oder *Berichte → Statusbericht* im SCS Manager) prüft Einstellungen, Erreichbarkeit der Dienste, das Snapshot-Verzeichnis, die Host-Timer, die Job-Warteschlangen und die WissKI-Container in einem Durchgang. Der Befehl endet mit 1, wenn etwas fehlschlägt. Die Punkte unten erklären, was zu tun ist.

Diese Checkliste gilt, nachdem die ganze Umgebung gestartet ist (`docker compose up -d`).

---

## Keycloak

- [ ] **Client-Secrets** — Die Secrets in `.env` müssen zum Keycloak-Realm passen. Pre-install schreibt den Realm aus der Vorlage mit `JUPYTERHUB_CLIENT_SECRET`, `NEXTCLOUD_CLIENT_SECRET`, `SCS_MANAGER_CLIENT_SECRET`, `SCS_DBMS_CLIENT_SECRET`, `SCS_DOCS_CLIENT_SECRET`, `WEBPROTEGE_OIDC_CLIENT_SECRET` und `KC_DIDMOS_CLIENT_SECRET`. Wurde der Realm importiert, bevor diese Werte standen, das Keycloak-Pre-install erneut ausführen oder das Secret je Client in der Keycloak-Admin-Konsole setzen (Clients → &lt;client&gt; → Credentials).

- [ ] **Plattform-Admin `scs_manager`** — `SCS_PLATFORM_ADMIN_EMAIL` und `SCS_PLATFORM_ADMIN_PASSWORD` in `.env` setzen (keine Anführungszeichen, Dollarzeichen, Backslashes oder Kommas). Ein frischer Realm-Import legt `scs_manager` in den Gruppen `KC_ADMIN_GROUPS` und `KC_USER_GROUPS` an. Keycloak importiert keine Benutzer in einen Realm, der schon existiert; dann `bash 01_scripts/keycloak/ensure-platform-admin.bash` ausführen. Das Skript setzt das Passwort nur, wenn es den Benutzer anlegt. Dieses Konto ist der Admin des Anwendungs-Realms. `KC_BOOTSTRAP_ADMIN_USERNAME` ist ein anderes Konto und öffnet nur die Keycloak-Admin-Konsole. Mitgliedschaft in `KC_ADMIN_GROUPS` gilt als Admin:

  | Dienst | Was die Gruppe gibt |
  |---|---|
  | SCS Manager | Drupal-Rolle `administrator`, nach `apply-openid-settings.bash` |
  | JupyterHub | Hub-Admin. Die Benutzergruppe bleibt nötig, um sich anzumelden |
  | Technische Doku | Die Realm-Rolle desselben Namens, geprüft von oauth2-proxy |
  | Drive | Nextcloud-Admin, nur wenn `KC_ADMIN_GROUPS` genau `admin` ist |

  `KC_ADMIN_GROUPS=admin` verwenden. Drive übernimmt den Namen der Keycloak-Gruppe, und die Admin-Gruppe von Nextcloud heißt `admin`. Bei einem anderen Namen sind die Mitglieder keine Drive-Admins, und Drive nimmt ihnen beim nächsten Login Admin-Rechte, die dort von Hand vergeben wurden (die Gruppen-Provisionierung entfernt jede Gruppe, die nicht im Token steht); `pre-install.sh` und `ensure-platform-admin.bash` warnen davor. Die Gruppe macht das Konto nicht zum OpenGDB-Admin, nicht zum WebProtégé-`SystemAdmin` und nicht zum Admin eines einzelnen Projekts. Das lokale API-Konto von WebProtégé bleibt `scs-manager` (Bindestrich), angelegt von `setup-api-key.bash`. Gibt es in Drupal schon einen lokalen Benutzer `scs_manager`, diesen vor dem ersten SSO-Login umbenennen, sonst legt Drupal `scs_manager_1` an. Die Rollenzuordnung macht das SSO-Konto trotzdem zum Administrator.

  **Bestehende Installation mit anderem Gruppennamen.** In dieser Reihenfolge auf `admin` umstellen, damit kein Admin zwischendurch die Drupal-Rolle `administrator` verliert:

  1. Keycloak-Admin-Konsole, Anwendungs-Realm: die Gruppe in `admin` umbenennen, ebenso die gleichnamige Realm-Rolle. Mitglieder und Rollenzuweisungen bleiben.
  2. `.env`: `KC_ADMIN_GROUPS=admin`; auch `OPEN_GDB_KEYCLOAK_ADMIN_GROUP`, falls es den alten Namen hatte.
  3. Direkt nach Schritt 1, bevor sich jemand anmeldet: `bash 01_scripts/scs-manager-stack/apply-openid-settings.bash --check`, dann ohne `--check`. Bis dahin nennt die Rollenzuordnung noch die alte Gruppe, und der nächste SSO-Login eines Admins würde ihm die Rolle nehmen.
  4. `docker compose up -d --force-recreate jupyterhub--jupyterhub--app core--docsauth--proxy`, damit JupyterHub und die Doku den neuen Namen lesen.
  5. Nach dem nächsten SSO-Login jedes Admins: die dann leere Drive-Gruppe mit dem alten Namen löschen (Drive, Benutzer).

  **Bestehende Installation ohne Gruppen-Provisionierung in Drive.** Drive macht die Mitglieder der Gruppe nur dann zu Admins, wenn es die Gruppen aus dem Token übernimmt. Der Post-Install-Hook `40-configure-user-oidc-bearer.sh` richtet das bei einer neuen Instanz ein; bei einer früher eingerichteten Instanz ist es aus, und dann sind die Admins trotz richtigem Gruppennamen keine Drive-Admins. Prüfen:

  ```bash
  docker exec -u www-data nextcloud--nextcloud--app php occ user_oidc:provider "SCS SSO Login" --output=json \
    | grep -o '"\(groupProvisioning\|mappingGroups\|groupWhitelistRegex\)":[^,}]*'
  ```

  Richtig sind `"groupProvisioning":true` und `"mappingGroups":"groups"`. Sonst einschalten; die übrigen Einstellungen des Providers bleiben:

  ```bash
  docker exec -u www-data nextcloud--nextcloud--app php occ user_oidc:provider "SCS SSO Login" \
    --group-provisioning=1 --mapping-groups=groups
  ```

  Ab dem nächsten SSO-Login trägt Drive jedes Konto in alle seine Keycloak-Gruppen ein (Admin-Gruppe, Nutzergruppe, Projektgruppen) und entfernt es aus jeder Drive-Gruppe, die nicht in seinem Token steht. Vor dem Einschalten `occ group:list` mit den Keycloak-Gruppen vergleichen: Mitglieder einer Gruppe, die es nur in Drive gibt, verlieren sie und damit auch die Gruppenordner und Freigaben dieser Gruppe. Diese vorher prüfen. Konten, die nicht aus Keycloak kommen (das lokale `admin`), ändern sich nicht.

- [ ] **SSO für die technische Doku** — Der Client `https://${SCS_DOCS_DOMAIN}` (Redirect `…/oauth2/callback`) schützt `/en/technical/` und `/de/technical/` über oauth2-proxy. Der Zugriff braucht die Keycloak-**Realm-Rolle** mit dem Namen von `KC_ADMIN_GROUPS` (`admin`). Die Realm-Vorlage hängt diese Rolle an die passende Admin-Gruppe. oauth2-proxy nutzt `OAUTH2_PROXY_ALLOWED_ROLES` (`realm_access.roles`). Die Benutzeranleitung (`/en/user/`, `/de/user/`) bleibt öffentlich. Der Client braucht den Default-Scope **roles**.

- [ ] **Gruppen für JupyterHub und WissKI** — Der Realm definiert die Gruppe `/wisski_admin` (in `00_custom_configs/keycloak/templates/realm/scs-realm.json.tpl`). JupyterHub entscheidet mit `KC_USER_GROUPS` (z. B. `user`) und `KC_ADMIN_GROUPS` aus `.env`, wer sich anmelden darf und wer Admin ist. Benutzer, die JupyterHub nutzen sollen, in die erlaubte Gruppe legen; WissKI-Admins in `wisski_admin`.

- [ ] **Gruppe `scs_user`** — Die Gruppe `scs_user` muss in Keycloak existieren (Realm → Groups). Fehlt sie, anlegen. Benutzer der SCS-Dienste (z. B. JupyterHub, SCS Manager) liegen üblicherweise in dieser Gruppe; an `KC_USER_GROUPS` ausrichten, wenn JupyterHub sie verwendet.

- [ ] **GID / Gruppen-Mappings** — Der Realm hat einen Client-Scope „groups“ mit Mappern für `groups` (oidc-group-membership-mapper) und `gids` (Benutzerattribut `gid`, mehrwertig). `auth_state_groups_key` in `jupyterhub/jupyterhub/jupyterhub_config.py` erwartet `groups` und `gids` im Token. Der JupyterHub-Client enthält den Scope „groups“ in der Realm-Vorlage **nicht** als Default oder optional. Damit Gruppenzugriff und Spawner-Gids funktionieren:
  - In der Keycloak-Admin-Konsole: Realm → Clients → &lt;JupyterHub-Client&gt; → Client scopes → den Realm-Scope **groups** als Default oder optional hinzufügen.
  - Wer Gids im Spawner nutzt, hängt denselben Scope an den JupyterHub-Client, damit Token und Userinfo `gids` enthalten.

- [ ] **Benutzerattribut `gid`** — Für Gids im JupyterHub-Spawner das Attribut `gid` (ein oder mehrere Werte) am Benutzer setzen: Users → &lt;user&gt; → Attributes.

---

## SCS Manager

- [ ] **OpenID-Config** — Pre-install schreibt `00_custom_configs/scs-manager-stack/openid/openid_connect.client.scs_sso.yml.tpl` nach `scs-manager-stack/custom_configs/openid_connect.client.scs_sso.yml`. Diese Config muss in Drupal ankommen (Config-Sync oder Installationsprofil).

- [ ] **OpenID-Verhalten** — Nach dem ersten Start des Managers `bash 01_scripts/scs-manager-stack/apply-openid-settings.bash` ausführen. Es zeigt den SSO-Button auf `/user/login`, lässt freigegebene Benutzer beim ersten SSO-Login ihr Drupal-Konto bekommen, beendet die Keycloak-Sitzung beim Logout und ordnet `KC_ADMIN_GROUPS` der Drupal-Rolle `administrator` zu. Ein erneuter Lauf setzt nur die Zuordnung für `administrator`; Zuordnungen anderer Rollen (z. B. `scs_user`) bleiben. Ein späterer SSO-Login nimmt die Rolle jedem Konto, das nicht in der Gruppe ist, auch Admins, die sie von Hand bekommen haben. Auf einer Site mit vorhandenen Administratoren zuerst mit `--check` ausführen: Das listet die Einstellungen, die sich ändern würden, und die aktuellen Administratoren, und speichert nichts; wer Admin bleiben soll, kommt vor dem echten Lauf in die Keycloak-Gruppe. Das Skript verknüpft SSO-Konten nicht über die E-Mail mit vorhandenen Drupal-Benutzern. Ohne den Lauf scheitert der erste SSO-Login mit „Only administrators can register new accounts“.

- [ ] **Snapshot-Pfad auf dem Host** — `bash 01_scripts/scs-manager-stack/apply-snapshot-host-path.bash` ausführen. Es speichert die Host-Seite des Snapshot-Mounts in der Manager-Einstellung `snapshotHostPath` und zieht das Hilfs-Image `alpine:latest`. Ohne den Lauf starten Snapshots und der Demo-Import Hilfscontainer auf einem leeren Verzeichnis und scheitern („Helper container … exited with code 1“).

- [ ] **Trusted Hosts / Proxy (SCS Manager)** — `00_custom_configs/scs-manager-stack/drupal/reverse-proxy.settings.php` und die Variablen `SCS_MANAGER_DRUPAL_TRUSTED_HOSTS` / `SCS_MANAGER_DRUPAL_PROXY_ADDRESSES` müssen zur Installation passen (das CIDR des Docker-Netzes `reverse-proxy`, z. B. `172.20.0.0/16`).

- [ ] **WissKI-Reverse-Proxy** — Unter `/admin/config/soda-scs-manager/settings` → WissKI **Drupal reverse proxy addresses** auf `auto` setzen, wenn der Stack hinter Traefik liegt (Voreinstellung auf SCS). Bestehende Portainer-Stacks brauchen `DRUPAL_PROXY_ADDRESSES=auto` und ein wisski-base-image, das `sync-reverse-proxy.sh` ausführt, danach den Drupal-Container neu erzeugen. `none` nur für eigenständige Stacks ohne TLS-Kante (z. B. lokales dockerWissKI).

- [ ] **WissKI / Portainer** — WissKI mit dem Portainer-API-Token konfigurieren: Endpoint (z. B. `1`), URLs für Anlegen, Lesen, Ändern und Löschen (z. B. `https://portainer.&lt;DOMAIN&gt;/api/stacks/...`). Die genauen Routen stehen im README.

- [ ] **Doku und Einstellungen** — Die SCS-Manager-Einstellungen unter `/admin/config/soda-scs-manager/settings` prüfen. Wenn das Produkt einen Doku-Pfad kennt, Basis-URL oder Pfad prüfen.

- [ ] **WebProtégé-API-Schlüssel** — Sobald WebProtégé läuft, legt `bash 01_scripts/webprotege/setup-api-key.bash` das Dienstkonto `scs-manager` mit der Rolle `ProjectCreator` an, erzeugt den Schlüssel und speichert ihn in den Manager-Einstellungen. Fertig, wenn `docker exec manager--drupal--app drush scs:check` keinen Fehler zum WebProtégé-API-Schlüssel meldet.
- [ ] **WebProtégé-Anwendungseinstellungen** — `bash 01_scripts/webprotege/set-application-settings.bash` setzt die Adresse von WebProtégé auf `https://${WEBPROTEGE_WEBPROTEGE_DOMAIN}` und die Systembenachrichtigungsadresse auf `WEBPROTEGE_SYSTEM_NOTIFICATION_EMAIL` (leer: `SCS_PLATFORM_ADMIN_EMAIL`, nur in ein leeres Feld). Aus der Adresse baut WebProtégé die Links in seinen E-Mails und die Permalinks; solange einer der Werte leer ist, zeigt es das Banner „WebProtégé is not configured properly“. WebProtégé hält die Einstellungen im Speicher, deshalb erzeugt das Skript `webprotege--webprotege--app` neu, wenn es etwas geändert hat (`--no-restart` gibt nur den Befehl aus); ein zweiter Lauf ändert nichts. Bestehende Installationen führen es ebenfalls einmal aus. Fertig, wenn das Banner weg ist und im WebProtégé-Log kein `Application host is not specified` mehr steht.

- [ ] **SMTP** — Ausgehende Post in Drupal muss funktionieren (z. B. Konfiguration → System → Grundeinstellungen → SMTP Authentication Support oder das verwendete Mailsystem). Ohne SMTP scheitert die Registrierung, weil Bestätigungs- oder Willkommensmails nicht hinausgehen.

---

## Nextcloud-Mount-Sidecar

- [ ] **rshared-Bind auf dem Host** — `/var/lib/scs/nextcloud-mounts` existiert und `findmnt -o PROPAGATION --target /var/lib/scs/nextcloud-mounts` enthält `shared`. Bevorzugt `systemctl enable --now scs-nextcloud-mounts.service` (Unit unter `01_scripts/global/`). Siehe [Nextcloud-Mount-Sidecar](../service-infrastructure/nextcloud-mount-sidecar.md).
- [ ] **Reconcile-Timer** — `systemctl list-timers scs-nextcloud-mount-reconcile.timer` zeigt den Timer, und `systemctl status scs-nextcloud-mount-reconcile.service` zeigt beide `drush`-Aufrufe mit `status=0/SUCCESS`. Ohne den Timer fehlen Mounts nach einem Neustart des Sidecars bis zum nächsten Drupal-Cron (alle paar Stunden). Installation: [Schritte vor dem Start](../initial-setup/pre-start-steps.md#host-preparation-once-per-host-before-startsh).
- [ ] **Demo-Warteschlange** — `systemctl list-timers scs-demo-queue.timer` zeigt den Timer. Ohne ihn bleibt ein Demo-Job liegen, dessen Hintergrundlauf nicht startete. Installation: [Schritte vor dem Start](../initial-setup/pre-start-steps.md#host-preparation-once-per-host-before-startsh).
- [ ] **Demo-Projekt** — Neue Benutzer bekommen ein Demo-Projekt nur, wenn eine aktive Demo-Version existiert. (1) `SCS_DEMO_ACCOUNT_PASSWORD` und `SCS_DEMO_ACCOUNT_EMAIL` in `.env` setzen (Keycloak braucht die Adresse, sonst bleibt der SSO-Login als `scs_demo` bei „Update Account Information“ stehen), den Manager neu erzeugen (`docker compose up -d manager--drupal--app`) und `docker exec -u www-data manager--drupal--app drush soda_scs_manager:demo-account` ausführen. (2) Entweder eine erste Version aus einem Quellprojekt unter `/admin/config/soda-scs-manager/demo-project` bauen oder ein Archiv mit `drush scs:demo-import <archive> --activate` importieren; die Prüfsumme `demo-v<version>.tar.gz.sha256` muss neben dem Archiv liegen. (3) Der [Snapshot-Pfad](#scs-manager) oben muss gesetzt sein. Fertig, wenn `drush cget soda_scs_manager.settings demo` eine `activeTemplateId` ungleich `0` zeigt. Details: [demo-project.md im Modul](https://git.drupalcode.org/project/soda_scs_manager/-/blob/4.x/docs/technical/demo-project.md).
- [ ] **WissKI-Update-Warteschlange** — `systemctl list-timers scs-wisski-update-queue.timer` zeigt den Timer. Ohne ihn bleibt ein WissKI-Update liegen, dessen Hintergrundlauf nicht startete, und die Seite zeigt weiter „Update running“. Installation: [Schritte vor dem Start](../initial-setup/pre-start-steps.md#host-preparation-once-per-host-before-startsh).
- [ ] **Sidecar gesund** — `docker compose ps nextcloud-mounter` ist healthy; kein Host-Port für `:5572`.
- [ ] **Manager-Anbindung** — `scs-manager--drupal` liegt in `nextcloud-mounter-net`, hat `NEXTCLOUD_MOUNTER_RC_*` / `NEXTCLOUD_MOUNTS_ROOT` und bindet das Mount-Verzeichnis nach `/mnt/nextcloud-mounts` (`rslave`). Das Override liegt in `00_custom_configs/scs-manager-stack/docker/`.
- [ ] **App-Passwort für Projekt-Mounts** — Nach der Nextcloud-Installation `bash 01_scripts/scs-nextcloud-stack/setup-project-mount-password.bash` ausführen. Es legt ein App-Passwort für `scs-jupyter` an, schreibt es als `NEXTCLOUD_PROJECT_MOUNT_APP_PASSWORD` in `.env` und erzeugt den Manager neu. Ohne das Passwort überspringt der Manager jeden Projekt-Mount („NEXTCLOUD_PROJECT_MOUNT_APP_PASSWORD is not set“).
- [ ] **rc-API nur vom Manager** — `scs-drush scs:nextcloud-status` (oder `curl` auf `http://nextcloud-mounter:5572/core/pid`); WissKI-Container erreichen diesen Host nicht.
- [ ] **Secrets** — `NEXTCLOUD_MOUNTER_RC_PASS` steht in `.env` (nicht leer). Wechseln, indem `.env` geändert und Sidecar plus Manager neu erzeugt werden.
- [ ] **WissKI extern** — Neue Stacks bekommen `NEXTCLOUD_MOUNT_MODE=external` und `NEXTCLOUD_USER_MOUNT_SOURCE=…/<owner>/<project-label>`; ältere Sync-Stacks nach der Migration neu ausrollen.

## Nextcloud

- [ ] **Reverse-Proxy, MIME und .well-known** — `start.sh` kopiert das nginx aus `00_custom_configs/scs-nextcloud-stack/reverse-proxy/nginx.conf`. Es sorgt für:
  - `.mjs`-Dateien mit dem MIME-Typ `application/javascript`
  - X-Forwarded-*-Header an PHP (behebt die Reverse-Proxy-Warnung)
  - `.well-known`-URLs für CalDAV, CardDAV, webfinger, nodeinfo

  Der Post-install-Hook setzt `trusted_proxies`, `forwarded_for_headers`, `forwarded_host_headers` und `forwarded_proto_headers`. Für eine bestehende Installation: `01_scripts/scs-nextcloud-stack/apply-nextcloud-proxy-and-region.bash`.

  Bleiben `.well-known`-Warnungen nach einer nginx-Änderung, den Reverse-Proxy neu starten: `docker compose restart nextcloud--nginx--edge`.

- [ ] **Wartungsfenster** — Post-install setzt das Wartungsfenster (z. B. Startstunde 22, Länge 6). Bleibt die Admin-Warnung, von Hand setzen: `occ config:system:set maintenance_window_start --type integer --value=22` und `maintenance_window_length --type integer --value=6`.

- [ ] **Telefon-Region** — `NEXTCLOUD_NEXTCLOUD_DEFAULT_PHONE_REGION` in `.env` setzen (z. B. `DE`), damit Container und Hook `default_phone_region` setzen. Oder im Container: `occ config:system:set default_phone_region --value=DE`.

- [ ] **MIME-Migrationen und Datenbankpflege** — Meldet die Admin-Oberfläche „MIME-Type-Migrationen verfügbar“ oder Datenbank-Warnungen (fehlende Indizes, Spalten, Primärschlüssel), vom Repo-Root `01_scripts/scs-nextcloud-stack/run-nextcloud-repair.bash` ausführen. Das Skript macht alle Pflegearbeiten einschließlich teurer Reparaturen und kann auf großen Instanzen lange dauern.

- [ ] **MariaDB-Version** — Nextcloud empfiehlt für diese Version MariaDB 10.6–11.4. Eine Warnung zu MariaDB 11.5+ ist ein Hinweis; ein Upgrade oder eine Angleichung der DB-Version kann später geplant werden.

- [ ] **E-Mail** — Den Mailserver über Umgebungsvariablen (empfohlen) oder die Admin-Oberfläche einrichten:
  - **Über Variablen:** `NEXTCLOUD_NEXTCLOUD_MAIL_*` in `.env` (siehe [E-Mail-Einrichtung](nextcloud-email.md)). Anwenden mit `01_scripts/scs-nextcloud-stack/configure-nextcloud-email.bash` oder durch einen Neustart des Nextcloud-Containers. Neue Installationen setzt der Post-install-Hook von selbst.
  - **Über die Oberfläche:** Einstellungen → Verwaltung → Grundeinstellungen → E-Mail-Server. SMTP-Server, Port und Zugangsdaten setzen. Mit „E-Mail senden“ prüfen.

  E-Mail braucht die Registrierung, das Zurücksetzen von Passwörtern und Benachrichtigungen.

- [ ] **AppAPI-Deployment-Daemon** (optional) — Wer externe Apps (Ex-Apps) über AppAPI installieren will, trägt einen Default-Deployment-Daemon unter Einstellungen → Verwaltung → AppAPI ein. Nur nötig für das externe App-Ökosystem von Nextcloud. Für die Kernfunktion nicht nötig.

- [ ] **Logs** — Unter Einstellungen → Verwaltung → Protokollierung Warnungen und Fehler ansehen. Häufig: fehlende Indizes (Repair-Skript), Cache-Warnungen (Redis läuft), Hintergrundjob-Warnungen (Cron läuft).

- [ ] **Apps** — Die Post-install-Hooks installieren `user_oidc`, OnlyOffice, Draw.io, Team Folders (`groupfolders`) und `scs_manager_integration`. Social Login wird entfernt, sobald `user_oidc` konfiguriert ist. Mit `occ app:list` prüfen, dass `groupfolders` und `scs_manager_integration` aktiv sind. Hooks laufen auf einer bestehenden Instanz nicht erneut. Fehlen Team Folders, den Hook einmal ausführen (er installiert `groupfolders`, bevor er die Integration aktiviert):

  ```bash
  docker exec -u www-data nextcloud--nextcloud--app \
    bash /docker-entrypoint-hooks.d/post-installation/22-install-scs-manager-integration.sh
  ```

  Danach Ordner für schon vorhandene Projekte eintragen:

  ```bash
  docker exec manager--drupal--app drush soda_scs_manager:backfill-project-team-folders --all --grant-nc-access
  ```

- [ ] **OpenID / Social Login** — Die Social-Login-App mit Keycloak konfigurieren:
  - Discovery-URL oder Issuer: `https://&lt;KC_DOMAIN&gt;/realms/&lt;KC_REALM&gt;` (z. B. `https://auth.scs.test/realms/main`).
  - Client-ID: dieselbe wie der Nextcloud-Client in Keycloak (üblicherweise `NEXTCLOUD_NEXTCLOUD_DOMAIN`, z. B. `https://drive.scs.test`).
  - Client-Secret: `NEXTCLOUD_CLIENT_SECRET` aus `.env`.
  - Redirect-URL: muss zur Nextcloud-Domain passen (z. B. `https://&lt;NEXTCLOUD_DOMAIN&gt;/apps/sociallogin/oidc/callback` oder wie die App es verlangt).

- [ ] **OnlyOffice / Draw.io** — Wenn die Post-install-Hooks liefen, in der Nextcloud-Verwaltung prüfen, dass OnlyOffice und Draw.io konfiguriert sind. Sonst von Hand einrichten.

---

## JupyterHub

- [ ] **Keycloak-Client** — Client-ID und Secret kommen aus der Umgebung (`CLIENT_ID` / `JUPYTERHUB_CLIENT_ID`, `CLIENT_SECRET` / `JUPYTERHUB_CLIENT_SECRET`). Callback- und Keycloak-URLs setzt das Compose-Override. Sie müssen zu den Redirect-URIs und Web-Origins des Keycloak-Clients passen.

- [ ] **Gruppen und Gids** — Den Keycloak-Scope „groups“ am JupyterHub-Client hinzufügen (siehe Keycloak oben), damit `auth_state_groups_key` `groups` und `gids` bekommt. `KC_USER_GROUPS` und `KC_ADMIN_GROUPS` in der JupyterHub-Umgebung müssen die Keycloak-Gruppennamen sein (z. B. `user` für erlaubte Benutzer und der Name der Admin-Gruppe für Admins).

---

## OpenGDB

- [ ] **Domain** — `OPEN_GDB_DOMAIN` gilt für das Traefik-Host-Routing und für `DJANGO_CSRF_TRUSTED_ORIGINS` / `DJANGO_ALLOWED_HOSTS` des AuthProxy. Sie muss zur öffentlichen URL passen (z. B. `ts.<SCS_SUBDOMAIN>.<SCS_BASE_DOMAIN>`).

- [ ] **Keycloak-OIDC-Client (SSO)** — AuthProxy kann zusätzlich zu lokalem Benutzer und Passwort über Keycloak anmelden. Einen vertraulichen OIDC-Client im Realm anlegen (Client authentication an) mit der Redirect-URI:
  ```
  https://${OPEN_GDB_DOMAIN}/accounts/oidc/keycloak/login/callback/
  ```
  Einen **Group-Membership**-Mapper hinzufügen, damit das ID-Token einen `groups`-Claim trägt. Einen Mapper für die Repository-Liste (Default-Name `gdb_repos`, repository-ids durch Leerzeichen getrennt; Benutzer- oder Gruppenattribut). Die Rollengruppen anlegen (Defaults: `gdb-admins`, `gdb-repo-managers`) und Benutzer zuweisen. Die Realm-Vorlage legt diesen Client **noch nicht** an — in der Keycloak-Admin-Konsole konfigurieren (oder `scs-realm.json.tpl` später erweitern).

- [ ] **SSO-Variablen** — In der Root-`.env` setzen (Compose mappt sie auf `KEYCLOAK_*` des AuthProxy):

  | Variable in `.env` | Zweck |
  |---|---|
  | `OPEN_GDB_KEYCLOAK_SERVER_URL` | Keycloak-Issuer, z. B. `https://${KC_DOMAIN}/realms/${KC_REALM}` (ohne Slash am Ende) |
  | `OPEN_GDB_KEYCLOAK_CLIENT_ID` | OIDC-Client-ID |
  | `OPEN_GDB_KEYCLOAK_CLIENT_SECRET` | OIDC-Client-Secret (muss zu den Keycloak-Credentials passen) |
  | `OPEN_GDB_KEYCLOAK_ADMIN_GROUP` | Keycloak-Gruppe → AuthProxy `Admin` (z. B. `gdb-admins`; leer = keine Gruppe wird Admin) |
  | `OPEN_GDB_KEYCLOAK_REPO_MANAGER_GROUP` | Keycloak-Gruppe → `Repository Manager` (Default `gdb-repo-managers`) |
  | `OPEN_GDB_KEYCLOAK_REPOS_CLAIM` | Optional; Claim-Name für Repo-IDs (Default `gdb_repos`) |

  Fehlt `OPEN_GDB_KEYCLOAK_SERVER_URL`, `OPEN_GDB_KEYCLOAK_CLIENT_ID` oder `OPEN_GDB_KEYCLOAK_CLIENT_SECRET`, bleibt SSO aus. Nach einer Änderung den AuthProxy neu erzeugen: `docker compose up -d --force-recreate opengdb--authproxy--proxy`.

- [ ] **SSO-Verhalten** — Bei jedem SSO-Login gleicht AuthProxy Rolle und Zugriff je Repository mit den Token-Claims ab (zerstörend: Rechte, die nicht in den Claims stehen, werden entfernt). Upstream: `open_gdb/README.md` → *Single Sign-On (SSO) with Keycloak*.

---

## Projektwebsite (scs-project-website-stack)

- [ ] **DB und VCL** — Pre-install legt Datenbank und Benutzer an und erzeugt das Varnish-VCL aus einer Vorlage. Beim manuellen Lauf: das Skript liegt in `01_scripts/scs-project-page/pre-install.bash` und verweist auf `00_custom_configs/scs-project-website/varnish/default.vcl.tpl`, die Vorlage liegt aber unter `00_custom_configs/scs-project-page/varnish/default.vcl.tpl`. Den Pfad unter `scs-project-page` nehmen, wenn das Skript scheitert. Nach dem Start müssen erzeugtes VCL und die Datenbank in Benutzung sein.

---

## phpMyAdmin / DBMS (mit Keycloak-SSO)

- [ ] **phpMyAdmin-SSO** — Für Keycloak-SSO von phpMyAdmin in `.env` setzen:
  - `SCS_DBMS_CLIENT_SECRET` — muss zum phpMyAdmin-Client in Keycloak passen (Client-ID: `https://${SCS_DBMS_DOMAIN}`)
  - `SCS_DBMS_FORWARD_AUTH_SECRET` — zufällige Zeichenkette für die Cookie-Signatur
  - `SCS_DBMS_FORWARD_AUTH_ENCRYPTION_KEY` — genau 32 Zeichen (z. B. hex) für die Cookie-Verschlüsselung
  - `COMPOSE_FILE` muss `00_custom_configs/phpmyadmin/docker/docker-compose.override.yml` enthalten (siehe `example-env`), damit die Signon-Dateien gemountet werden
  - Keycloak-Pre-install erneut ausführen, damit der phpMyAdmin-Client in den Realm kommt, oder den Client von Hand anlegen mit Redirect-URI `https://${SCS_DBMS_DOMAIN}/_oauth`

- [ ] **phpMyAdmin-Signon (Keycloak-Zugangsdaten je Benutzer)** — phpMyAdmin liest `preferred_username` und `mariadb_password` aus dem Keycloak-JWT. Ein MariaDB-Konto entsteht, wenn jemand eine SQL-Komponente anlegt oder zu einem Projekt mit SQL-Datenbanken hinzukommt; das Passwort wird nach Keycloak `mariadb_password` synchronisiert. Projektmitglieder melden sich per SSO an phpMyAdmin an und erreichen die Datenbanken ihrer Projekte.

- [ ] **phpMyAdmin Configuration Storage (pmadb)** — Gegen „Configuration storage … not OK“ `SCS_DBMS_PMA_PASSWORD` in `.env` setzen (eine beliebige zufällige Zeichenkette), `./start.sh` ausführen, damit die phpMyAdmin-Datenbank und der Kontrollbenutzer entstehen, dann phpMyAdmin neu starten. Siehe [phpMyAdmin configuration storage](https://docs.phpmyadmin.net/en/latest/setup.html#phpmyadmin-configuration-storage).

- [ ] **ERR_TOO_MANY_REDIRECTS** — Dann scheitert der OAuth-Token-Tausch. Siehe [DBMS-SSO-Redirect-Schleife](../troubleshooting/dbms-sso-redirect-loop.md): `SCS_DBMS_CLIENT_SECRET` muss exakt zu Keycloak passen, Keycloak-Pre-install erneut ausführen oder die Redirect-URI prüfen.

---

## Weitere Dienste

- [ ] **Portainer** — Beim ersten Besuch das Admin-Konto anlegen. Ein [Access Token](https://docs.portainer.io/api/access#creating-an-access-token) für SCS Manager/WissKI erzeugen. Die GitHub Container Registry (ghcr.io) hinzufügen, wenn private Images aus der Oberfläche gezogen werden sollen.

- [ ] **Traefik** — Dashboard und Let’s-Encrypt-Zertifikate kommen aus Labels und Umgebung. `SCS_TRAEFIK_*` prüfen (Domain, E-Mail, Basic-Auth-Benutzer/Hash) und die Middleware-Reihenfolge, wenn sie für die Installation wichtig ist.
