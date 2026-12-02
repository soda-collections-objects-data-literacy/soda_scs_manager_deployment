# Skriptkatalog

Die Betriebsskripte liegen unter `01_scripts/`. Sie vom **Repo-Root** ausführen, außer ein Skript sagt etwas anderes. Gemeinsame Container-DNS-Defaults: `01_scripts/global/scs-container-names.bash` (nach `.env` einbinden).

Dazu: [Infrastrukturinventar](inventory.md), [Eigene Configs](custom-configs.md), [Schritte vor dem Start](../initial-setup/pre-start-steps.md), [Wartung](../maintenance/index.md).

## Lebenszyklus

| Phase | Einstieg | Was läuft |
|-------|----------|-----------|
| Erste Host-Vorbereitung | systemd-Units + `setup-nextcloud-mounts.sh` | FUSE-Mount-Verzeichnis, Snapshot-Verzeichnisse |
| Bootstrap | `./start.sh` | Netz, Overrides kopieren, MariaDB starten, alle `**/pre-install.sh` |
| Update im Betrieb | `01_scripts/global/update-stack.bash` | Fetch/FF, Neubau/Neu erzeugen; `--prime` für Produktion |
| Doku veröffentlichen | `01_scripts/global/build-docs.bash` | Zensical DE+EN → `./site` (`core--docs--app`) |
| Backup | `01_scripts/global/backup-all-services.bash` | Ruft die Backup-Skripte je Stack → `/srv/backups/` |
| Release pushen | `01_scripts/global/push-release-plan.bash` | Führt `plans/push-plan.txt` nach `/scs-release-prep` aus |

---

## Global (`01_scripts/global/`)

| Skript / Unit | Wirkung | Wann |
|---------------|---------|------|
| `pre-install.sh` | Legt das Snapshot-Verzeichnis an (`/srv/backups/scs-manager/snapshots`, UID 33); ruft das Nextcloud-Mount-Setup | `start.sh` |
| `setup-nextcloud-mounts.sh` | Idempotenter rshared-Bind von `NEXTCLOUD_MOUNTS_ROOT` | Manuell / Pre-install; systemd bevorzugen |
| `local-tls.bash` | Profil für die lokale Entwicklung: lokale CA (in `local-tls-ca/`, auf die SCS-Domain beschränkt) und Wildcard-Zertifikat, Traefik-`tls.yml`, CA-Bundle und WebProtégé-Truststore (in `local-tls/`) — siehe [Local development](../initial-setup/local-development.md) | Einmal je Entwicklungsmaschine; erneut nach `docker compose build` und für neue WissKI-SANs |
| `scs-container-names.bash` | Defaults für `SCS_CONTAINER_*` | Von Betriebsskripten eingebunden |
| `backup-functions.bash` | Gemeinsame Backup-Helfer (Aufbewahrung, Volume-tar) | Von Backup-Skripten eingebunden |
| `backup-all-services.bash` | Führt jedes Stack-Backup aus | Manuell / Cron |
| `build-docs.bash` | Baut die Doku nach `site/` für `core--docs--app` | Manuell nach Doku-Änderungen |
| `update-stack.bash` | Prüft/wendet Submodul- und Compose-Änderungen an; Pfad `--prime` | Manuell |
| `push-release-plan.bash` | Pusht Commits/Tags aus `plans/push-plan.txt` und legt GitHub-Releases an (`gh-release`; eine SSH-Passphrase) | Manuell |
| `php-security-mitigation.bash` | Prüft, setzt oder nimmt vorübergehende PHP-CVE-Maßnahmen in Containern zurück | Manuell |
| `truncate-runtime-logs.bash` | Kürzt Nextcloud- und MariaDB-Slow-Logs in den Containern | Manuell |
| `delete.sh` | `compose down` und löscht benannte Volumes (**zerstörend**) | Nur manuell |

### Systemd-Units

Aus `01_scripts/global/` nach `/etc/systemd/system/` kopieren, dann `daemon-reload` und `enable --now`.

| Unit | Wirkung |
|------|---------|
| `scs-nextcloud-mounts.service` | Shared Bind für FUSE-Mounts, bleibt über den Boot erhalten |
| `scs-nextcloud-mount-reconcile.service` + `.timer` | `drush scs:nextcloud-reconcile` plus Projekt-Reconcile plus Heartbeat (etwa jede Minute) |
| `scs-demo-queue.service` + `.timer` | `drush queue:run soda_scs_manager_demo` plus Heartbeat |
| `scs-wisski-update-queue.service` + `.timer` | `drush queue:run soda_scs_manager_wisski_update` plus Heartbeat |

Die Heartbeats speisen `drush scs:check` und den Statusbericht des Managers, damit ein fehlender Timer sichtbar ist.

---

## Je Stack

### Datenbank

| Skript | Wirkung | Wann |
|--------|---------|------|
| `database/db-snapshot.bash` | `mariadb-dump` (optional plus tar) für eine Datenbank | Manuell / `update-stack --prime` |

### Keycloak

| Skript | Wirkung | Wann |
|--------|---------|------|
| `keycloak/pre-install.sh` | Legt KC-DB und Benutzer an; `envsubst` der Realm-Vorlage → `keycloak/import/` (einschließlich Plattform-Admin `scs_manager`) | `start.sh` |
| `keycloak/ensure-platform-admin.bash` | Legt `scs_manager` in einem bestehenden Realm an und stellt beide Gruppen sicher; Passwort nur beim Anlegen | Einmal, wenn der Realm schon existiert |
| `keycloak/keycloak-backup.bash` | Sichert die Keycloak-Datenbank | Backup-Orchestrator |

### SCS Manager

| Skript | Wirkung | Wann |
|--------|---------|------|
| `scs-manager-stack/pre-install.sh` | Manager-DB und Benutzer; erzeugt das OpenID-Client-YAML nach `scs-manager-stack/custom_configs/` | `start.sh` |
| `scs-manager-stack/scs-manager-backup.bash` | DB und Volumes (Wartungsmodus) | Backup |
| `scs-manager-stack/fix-www-data-shared-edit.bash` | setgid/ACL auf Custom-Modul und Theme für gemeinsames Bearbeiten | Manuell (root) |
| `scs-manager-stack/apply-openid-settings.bash` | Setzt `openid_connect.settings` (SSO-Button, SSO-Registrierung, Logout-Pfad, Administrator-Rolle aus `KC_ADMIN_GROUPS`); `--check` zeigt die Änderungen und die aktuellen Administratoren, ohne zu speichern | Einmal nach dem ersten Manager-Start |
| `scs-manager-stack/apply-snapshot-host-path.bash` | Setzt `snapshotHostPath` aus dem Snapshot-Mount des Managers; zieht `alpine:latest` für Hilfscontainer | Einmal nach dem ersten Manager-Start |
| `scs-manager-stack/run-kernel-tests.bash` | Führt die Kernel-Tests des Moduls parallel gegen eine Wegwerf-MariaDB im RAM aus (danach entfernt); `-j` setzt die Zahl paralleler Prozesse | Nur auf Dev, vor einem Modul-Release |
| `scs-manager-stack/cleanup.sh` | Entfernt Manager-DB, Benutzer und die OIDC-Datei (**zerstörend**) | Manuell |

### Nextcloud

| Skript | Wirkung | Wann |
|--------|---------|------|
| `scs-nextcloud-stack/pre-install.sh` | Nextcloud-DB, Benutzer, Grants; `custom_apps` gehört `www-data` | `start.sh` |
| `scs-nextcloud-stack/setup-project-mount-password.bash` | App-Passwort von `scs-jupyter` nach `.env` (`NEXTCLOUD_PROJECT_MOUNT_APP_PASSWORD`), erzeugt den Manager neu | Einmal nach der Nextcloud-Installation |
| `scs-nextcloud-stack/start-services.bash` / `stop-services.bash` | Startet oder stoppt die Drive-Container allein | Manuell |
| `scs-nextcloud-stack/nextcloud-backup.bash` | DB und Volumes (von `backup-all` genutzt) | Backup |
| `scs-nextcloud-stack/backup-nextcloud.bash` | Alternatives Backup mit Wartungsmodus | Backup |
| `scs-nextcloud-stack/restore-nextcloud.bash` | Stellt DB und Daten-Volume wieder her | Manuell |
| `scs-nextcloud-stack/apply-nextcloud-proxy-and-region.bash` | `occ`: Trusted Proxies, Overwrite-URLs, Telefon-Region | Manuell / nach der Einrichtung |
| `scs-nextcloud-stack/configure-nextcloud-email.bash` | SMTP aus `.env` über `occ` | Manuell |
| `scs-nextcloud-stack/fix-onlyoffice-jwt.bash` | Gleicht das OnlyOffice-JWT zwischen Nextcloud und Document Server ab | Manuell |
| `scs-nextcloud-stack/fix-nextcloud-warnings.bash` | Gemeinsame Warnungsbehebung (Proxy, AppAPI, Repair) | Manuell |
| `scs-nextcloud-stack/run-nextcloud-repair.bash` | `maintenance:repair` plus fehlende Indizes | Manuell |
| `scs-nextcloud-stack/clean-nextcloud.bash` | Baut Nextcloud ab und löscht die DB (**zerstörend**) | Manuell |

### JupyterHub

| Skript | Wirkung | Wann |
|--------|---------|------|
| `jupyterhub/pre-install.sh` | Lädt OpenRefine und entpackt es in die Hub-Freigabe | `start.sh` |
| `jupyterhub/jupyterhub-backup.bash` | Hub-Volumes (plus Gruppenkarte / Benutzer-Volumes) | Backup |

### OpenGDB

| Skript | Wirkung | Wann |
|--------|---------|------|
| `open_gdb/open_gdb-backup.bash` | RDF4J- und AuthProxy-Volumes | Backup |
| `open_gdb/migrate-repositories-to-lmdb.py` | Migriert RDF4J-Repos von NativeStore nach LMDB | Manuelle Migration |

### WebProtégé

| Skript | Wirkung | Wann |
|--------|---------|------|
| `webprotege/webprotege-backup.bash` | MongoDB- und App-Volumes | Backup |
| `webprotege/configure-oidc.bash` | Ändert `WEBPROTEGE_OIDC_*` in `.env` und erzeugt WebProtégé neu (neue Installationen bekommen SSO aus `example-env` und der Realm-Vorlage) | Manuell |
| `webprotege/setup-api-key.bash` | Dienstkonto `scs-manager` (Rolle `ProjectCreator`), API-Schlüssel in die Manager-Einstellungen | Einmal, wenn WebProtégé läuft |
| `webprotege/set-application-settings.bash` | Adresse von WebProtégé (`WEBPROTEGE_WEBPROTEGE_DOMAIN`) und Systembenachrichtigungsadresse (`WEBPROTEGE_SYSTEM_NOTIFICATION_EMAIL`, sonst `SCS_PLATFORM_ADMIN_EMAIL`) in MongoDB; erzeugt WebProtégé neu, wenn sich etwas geändert hat | Einmal, wenn WebProtégé läuft; idempotent |

### Projektwebsite

| Skript | Wirkung | Wann |
|--------|---------|------|
| `scs-project-website-stack/pre-install.sh` | Website-DB und Benutzer | `start.sh` (wenn der Stack aktiv ist) |
| `scs-project-website-stack/backup.sh` | DB und Volumes | Backup |
| `scs-project-website-stack/uninstall.sh` | Entfernt das erzeugte Varnish-Config-Verzeichnis | Manuell |

### WissKI (Portainer-Instanzen)

| Skript | Wirkung | Wann |
|--------|---------|------|
| `wisski/apply-performance-tuning.bash` | Stellt PHP-FPM, Varnish und Triplestore-URLs an einer laufenden Instanz ein | Manuell |

---

## Zerstörende Skripte

Nur als letzter Ausweg; sie löschen Daten oder bauen Stacks ab:

- `01_scripts/global/delete.sh`
- `01_scripts/scs-manager-stack/cleanup.sh`
- `01_scripts/scs-nextcloud-stack/clean-nextcloud.bash`
