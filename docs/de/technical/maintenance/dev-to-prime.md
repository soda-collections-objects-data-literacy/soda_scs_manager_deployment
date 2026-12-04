# Änderungen von Dev auf Prime bringen

Dev-Checkout: `/var/www/deploy/soda_scs_manager_deployment`. Prime-Checkout: `/var/deploy/soda_scs_manager_deployment`. Die `.env` wird nicht committet und nicht von Dev nach Prime kopiert.

Es gibt zwei Wege. Nimm den, der zur Änderung passt. Haben sich beide geändert, zuerst Weg A auf Dev pushen. Auf Prime zuerst das Deployment auschecken und den Manager-Container erst am Ende von Weg B neu erzeugen.

## Kurzablauf

1. **Auf Dev:** `/scs-release-prep` (Skill) — Commits, Changelogs, Tags, `plans/push-plan.txt`. Details: [Release vorbereiten](release-prep.md).
2. **Auf Dev:** `01_scripts/global/push-release-plan.bash` (vorher `--dry-run`). Die Handgriffe während des Pushs erledigen (z. B. Release-Node auf drupal.org) und warten, bis die Image-Builds grün sind.
3. **Auf Dev:** `/prime-deploy` ([Prime von Dev aus steuern](#prime-von-dev-aus-steuern)). Der Skill führt `ssh prime check` aus, zeigt den Plan und startet nach deinem Ja `ssh prime apply`. Danach prüft er das Ergebnis und trägt die WissKI-Komponentenversion ein.
4. **Auf Prime, von Hand:** nur, was der Wrapper nicht kann. Der Push-Plan führt diese Schritte als `todo Prime (manual)`: systemd-Units (`sudo`), Nextcloud-Repair, Keycloak-Konsole, neue `.env`-Werte und Einstellungen, drush-Befehle aus dem Changelog.

Schritt 3 ohne Dev-Host, eingeloggt auf Prime:

```bash
cd /var/deploy/soda_scs_manager_deployment
./01_scripts/global/update-stack.bash --prime --check   # nur der Plan, ändert nichts
./01_scripts/global/update-stack.bash --prime --apply   # nachdem du den Plan gelesen hast
```

Die Wege A und B unten bleiben die Referenz dafür, was hinter den Schritten steckt.

## Was `--prime` auf Prime macht

`update-stack.bash --prime` erledigt die Prime-Seite beider Wege: Weg A, Schritt 2 und 3, und Weg B, Schritt 5.

`--check` zeigt, welche Repos auf welchen festgehaltenen Zeiger gehen (mit Commit-Log), was gebaut, neu erzeugt und kopiert wird, welche Systemd-Units abweichen, die neuen CHANGELOG-Abschnitte, die aktuellen Drupal-Checks und die WissKI-Component-Version-Werte für die Manager-Settings. Es endet mit 1, wenn etwas das Update blockiert, zum Beispiel nicht committete Änderungen.

`--apply` macht dann:

1. Das Deployment wird vorgespult, danach läuft `git submodule update --init --recursive` ohne `--remote`.
2. Eine geänderte Override-Quelle wird nach `scs-manager-stack/` kopiert, außer die Kopie dort hat lokale Änderungen (die Projekt-Website bleibt unberührt, siehe [Die Projekt-Website bleibt außen vor](#die-projekt-website-bleibt-auen-vor)).
3. Geänderte Systemd-Units werden als root installiert, sonst gibt das Skript die `sudo`-Befehle aus.
4. Vor dem ersten neu erzeugten Container werden alle Datenbanken nach `/srv/backups/pre-update/<Zeitstempel>/` gesichert. Wechselt die Nextcloud-Version, läuft zusätzlich `backup-nextcloud.bash`.
5. Die betroffenen Container werden gebaut und neu erzeugt (Tabelle in [Schritt 3](#3-die-betroffenen-container-neu-erzeugen)).
6. Das SCS-Manager-Image wird gezogen und das Log verfolgt ([Weg B, Schritt 5](#5-auf-prime-das-image-starten)), aber nur, wenn der Container keinen Bind-Mount auf Modul oder Theme hat.
7. Das neueste SemVer-Tag von `wisski-base-image-production` wird auf den Host gezogen (nur Cache; laufende WissKI-Stacks werden nicht neu erzeugt).
8. Geprüft werden `docker compose ps`, `drush updatedb:status`, `drush scs:check --problems`, die aktiven Themes und `occ status` von Nextcloud. Steht ein Datenbank- oder App-Upgrade aus (`needsDbUpgrade`), antwortet Nextcloud auf jede Anfrage mit 503, obwohl der Container gesund aussieht. Hat der Lauf eine Datenbanksicherung geschrieben, führt das Skript dann `occ upgrade` aus, sonst schlägt die Prüfung fehl.
9. Am Ende stehen die übrigen Handgriffe: `sudo`-Befehle, der Nextcloud-Repair, die fetten Zeilen aus den CHANGELOGs und die WissKI-Component-Version-Werte für `/admin/config/soda-scs-manager/wisski-versions/add` (Version, WissKI-Stack, WissKI Image, Package Environment, Default Data Model Recipe, Starter Recipe), wenn ein neueres Image noch nicht konfiguriert ist.

Optionen: `--no-snapshot` lässt die Datenbanksicherung weg, `--since <Commit>` legt den Deployment-Commit fest, ab dem verglichen wird (Standard: das letzte erfolgreiche `--prime --apply`), und `--offline` plant ohne Fetch. Braucht der SSH-Key eine Passphrase, liest Git öffentliche Repos über HTTPS.

`SCS_MANAGER_IMAGE_VERSION` wird nur angezeigt. Mit einer vollen Version wie `3.3.1` kommt kein neueres Manager-Image, bis dort `3` steht.

### Issues auf Prime

Commits, die zu einem GitHub-Issue gehören, tragen `Refs #n` (eigenes Repo) oder `Refs owner/repo#n` in der Nachricht. `--check` und `--apply` listen diese Issues für alle Repos auf, die sich bewegen. Nach einem grünen `--apply` prüft der Skill `/update-stack`, was jedes Issue auf Prime erwartet, entwirft pro Issue einen Kommentar und postet ihn nach deiner Bestätigung; erledigte Issues schließt er. Welches Repo welche Issues führt: `.cursor/rules/issue-tracking.mdc`.

#### GitHub CLI auf Prime

Einmal pro Host, als der Benutzer, der auf Prime Claude Code startet:

```bash
sudo apt install gh
gh auth login --with-token < token.txt   # danach token.txt löschen
gh auth status
```

Nimm ein Fine-grained Personal Access Token für die Organisation `soda-collections-objects-data-literacy`, beschränkt auf die Repos aus der Issue-Tracking-Regel, mit **Issues: read and write** (Metadata: read kommt automatisch dazu). Code-Zugriff braucht es nicht. Ohne `gh` zeigt der Skill die Kommentare zum Selbst-Posten an.

## Prime von Dev aus steuern

Statt sich auf Prime einzuloggen, führt der Skill `/prime-deploy` dasselbe Update vom Dev-Host aus: `ssh prime check`, `ssh prime apply`, Logs, Drupal-Checks und die WissKI-Komponentenversion. Er nutzt einen eigenen SSH-Schlüssel, der auf Prime nichts kann außer einen festen Wrapper aufzurufen.

`apply` deckt die Wege A und B auf Prime ab: Es checkt Deployment und Submodule aus, kopiert die Overrides, legt einen Snapshot an, baut oder erzeugt die geänderten Dienste neu, startet das neue Manager-Image und holt das neueste WissKI-Image. Deshalb enthält der Push-Plan für Prime keine Zeilen mit `git pull` oder `docker compose`, nur `todo Prime: /prime-deploy`. Vorher muss alles gepusht sein: Prime folgt `origin/main` des Deployments.

**Sicherheitsmodell.**

- Der private Schlüssel `scs-prime` liegt nur auf deinem Arbeitsrechner und hat eine Passphrase. Auf den Dev-Host kommt er über das Agent-Forwarding der Remote-Sitzung deines Editors. Zugriff gibt es also nur, solange du verbunden bist und den Schlüssel geladen hast (`ssh-add -t 2h`). Andere User auf dem Dev-Host kommen nicht an deinen Agent-Socket; root auf dem Dev-Host schon, solange du verbunden bist. Das verhindert nur ein FIDO2-Schlüssel (`ed25519-sk`, eine Berührung pro Verbindung).
- Auf Prime ist der Schlüssel eingeschränkt durch `from=` (nur die Tunnel-Adresse des Dev-Hosts, siehe [Zugang per WireGuard](#zugang-per-wireguard)), `restrict` (kein Forwarding, kein Terminal) und `command=` (nur `/usr/local/bin/scs-prime-remote`). Der Wrapper erlaubt eine feste Liste von Unterbefehlen und prüft jedes Argument; es gibt keine Shell, kein `sudo`, keinen freien `docker`-Aufruf.
- Der Wrapper ist eine root-eigene Kopie. Ein `git pull` auf Prime ändert nicht, was der Schlüssel darf; dafür musst du ihn neu installieren.
- Jeder Aufruf landet im Syslog mit dem Tag `scs-prime-remote` (`journalctl -t scs-prime-remote`).

**Einrichtung, einmalig.**

1. Arbeitsrechner: `ssh-keygen -t ed25519 -f ~/.ssh/scs-prime` (mit Passphrase; mit Hardware-Schlüssel `-t ed25519-sk`).
2. Dev-Host, dein User: `scs-prime.pub` nach `~/.ssh/scs-prime.pub` kopieren (`chmod 600`) und in `~/.ssh/config` eintragen:

    ```
    Host prime
      HostName <Tunnel-Adresse von Prime>
      User <Deploy-User auf Prime>
      IdentityFile ~/.ssh/scs-prime.pub
      IdentitiesOnly yes
      ControlMaster auto
      ControlPath ~/.ssh/cm-%C
      ControlPersist 20m
    ```

    `IdentityFile` zeigt auf die öffentliche Hälfte: Dann bietet ssh aus dem Agent nur diesen Schlüssel an.

3. Prime: den Wrapper installieren und den Schlüssel für den Deploy-User freigeben (Mitglied der Gruppe `docker`):

    ```bash
    sudo install -o root -g root -m 755 \
      /var/deploy/soda_scs_manager_deployment/01_scripts/global/prime-remote.bash \
      /usr/local/bin/scs-prime-remote
    ```

    In `~/.ssh/authorized_keys`:

    ```
    from="<Tunnel-Adresse des Dev-Hosts>",restrict,command="/usr/local/bin/scs-prime-remote" ssh-ed25519 AAAA… scs-prime-remote
    ```

4. Prime: deinen normalen Schlüssel, den der Agent ebenfalls auf den Dev-Host weiterreicht, auf die Tunnel-Adresse deines Arbeitsrechners beschränken: `from="<Tunnel-Adresse des Arbeitsrechners>"` vor seine Zeile in `authorized_keys`. Ist der Dev-Host eine VM hinter dem NAT des Arbeitsrechners, teilen sich beide eine Adresse; dann hält das den Schlüssel nicht mehr vom Dev-Host fern.

**Jede Sitzung.** Auf dem Arbeitsrechner `ssh-add -t 2h ~/.ssh/scs-prime`, dann auf Dev `/prime-deploy`. `ssh prime help` listet die Befehle. `apply` läuft auf Prime losgelöst weiter, auch wenn die Verbindung abbricht; `ssh prime apply-log --follow` hängt sich wieder an.

**Demo-Versionen.** Eine auf Dev gebaute Demo-Version kommt als ein Archiv nach Prime. Auf Dev schreibt `docker exec -u www-data manager--drupal--app drush soda_scs_manager:demo-export <Version>` die Datei `demo-v<Version>.tar.gz` und ihre `.sha256`-Datei nach `/srv/backups/scs-manager/snapshots/_demo-templates/_exports/`. Beide kopierst du vom Arbeitsrechner aus mit deinem normalen Schlüssel (durch den Tunnel) nach `/srv/backups/scs-manager/snapshots/_demo-templates/_incoming/` auf Prime, z. B. `scp -3 dev:…/_exports/demo-v<Version>.tar.gz{,.sha256} prime-admin:…/_incoming/`; der Deploy-User braucht dort einmalig Schreibrecht (`sudo install -d -o <Deploy-User> -g www-data -m 2775 …/_incoming`). Danach `ssh prime demo-import demo-v<Version>.tar.gz [--activate]`; der Wrapper liest nur reine `demo-v*.tar.gz`-Namen aus diesem Ordner, das Modul prüft Prüfsumme, Einträge und Version. `ssh prime demo-versions` listet die Versionen; `ssh prime demo-account` richtet das Service-Konto `scs_demo` ein, sobald `SCS_DEMO_ACCOUNT_PASSWORD` in der `.env` auf Prime steht und der Manager-Container neu erzeugt wurde.

**Grenzen.** Git auf Prime hat über diesen Schlüssel keinen Agent und liest öffentliche Repos daher über HTTPS; ein privates Repo braucht Zugangsdaten auf Prime. `sudo`-Schritte (systemd-Units) und alles außerhalb des Wrappers bleiben manuell auf Prime.

### Zugang per WireGuard

SSH auf Prime nimmt Anmeldungen nur durch einen WireGuard-Tunnel an; von außen ist Port 22 auf dem Host selbst zu und nur der UDP-Port des Tunnels offen. Dem Tunnel ist die öffentliche Adresse des Clients egal, also funktionieren auch ein Dev-Host oder Arbeitsrechner hinter einem Heimanschluss mit täglich wechselnder Adresse.

| Teil | Wo | Warum |
|---|---|---|
| Hub `wg0`, `10.14.14.1/24`, UDP 51820 | Prime, Host-Dienst `wg-quick@wg0` | startet beim Booten und läuft weiter, wenn der Docker-Daemon ausfällt; kein Forwarding, kein NAT |
| Client `wg-prime`, z. B. `10.14.14.2/32` | Arbeitsrechner, `wg-quick@wg-prime` | Split-Tunnel: nur `10.14.14.0/24` geht hindurch |
| Dev-VM | hinter dem NAT des Arbeitsrechners | braucht keinen eigenen Tunnel, sie kommt mit der Adresse des Arbeitsrechners an; ein Dev-Host anderswo bekommt einen eigenen Peer |
| sshd | Prime, alle Adressen, `AllowUsers <User>@10.14.14.0/24` | an die Tunnel-Adresse gebunden, würde sshd nicht starten, wenn `wg0` beim Booten fehlt; `AllowUsers` lehnt jede Anmeldung von außerhalb des Tunnels ab, ohne die Firewall-Regeln von Docker anzufassen; Schlüssel nur aus `authorized_keys`, damit die Prüfung unten alle sieht (Ubuntu liest sonst auch `authorized_keys2`) |
| SSH-Sperre | Prime, nftables-Tabelle `ssh_wireguard_only`, Unit `ssh-wireguard-only.service` | verwirft TCP 22 außer auf `wg0` und `lo`; die eigene Tabelle berührt sonst nichts, Docker-Regeln und Container-Verkehr bleiben unverändert; lädt beim Booten vor dem Netz, unabhängig von Docker |
| `authorized_keys` | Prime | jeder Schlüssel trägt `from=` mit einer Tunnel-Adresse |
| Noteingang | Konsole und Rescue-System des Hosters | außerhalb des Netzes: Login mit lokalem Passwort an der Konsole (bei einem dedizierten Server eine KVM-Konsole auf Anfrage), unabhängig von sshd und Netz; das Rescue-System bootet nach einem Reset über die Weboberfläche des Hosters. Kein SSH-Weg führt am Tunnel vorbei. |

Nimm ein Subnetz, das kein anderer Tunnel auf deinen Rechnern nutzt; `10.14.14.0/24` ist der Standard der Beispiele und des Prüfskripts. Die Beispiele liegen in `00_custom_configs/wireguard/` und halten die privaten Schlüssel in eigenen Dateien.

Eine Host-Firewall (ufw) braucht es dafür nicht. Auf einem Docker-Host würde `ufw enable` auch Container aussperren, die den Host über `host-gateway` erreichen (Manager und Nextcloud erreichen so Keycloak), und Ports, die Docker veröffentlicht, gehen ohnehin an ufw vorbei.

Jeder Account, der sich per SSH anmeldet, muss in `AllowUsers` stehen und Prime durch den Tunnel erreichen: jeder Benutzer bekommt einen eigenen Peer (siehe „Weiterer Benutzer“ unten). SSH von Prime auf sich selbst (`localhost`) wird ebenfalls abgelehnt.

**Rücksetzer.** Jeder Schritt, der dich aussperren kann, beginnt mit einem `at`-Job, der nach 10 Minuten den alten Stand wiederherstellt. Lass eine zweite Sitzung offen, teste in einer neuen und lösche den Job danach (`atq`, `atrm <Nummer>`).

**Einrichtung, einmalig.**

1. Prime: zuerst der Noteingang. Dein Admin-User braucht ein lokales Passwort (`sudo passwd -S <Admin-User>` zeigt `P`, sonst `sudo passwd <Admin-User>`). Melde dich einmal über die Konsole des Hosters an und finde heraus, wie du sein Rescue-System bootest.
2. Prime: der Hub. Vorher prüfen, dass kein Docker-Netz und keine andere Route das Subnetz belegt (`ip route | grep '^10\.14\.'` gibt nichts aus), und dass das inotify-Limit Luft hat: Auf einem Host mit vielen Containern erreicht root den Standard von 128 Instanzen, und `systemctl enable` scheitert dann mit `Failed to allocate directory watch: Too many open files`.

    ```bash
    echo 'fs.inotify.max_user_instances = 1024' | sudo tee /etc/sysctl.d/60-inotify.conf
    sudo sysctl --system
    sudo apt install wireguard at
    sudo systemctl enable --now atd
    sudo sh -c 'umask 077; [ -e /etc/wireguard/wg0.key ] || wg genkey > /etc/wireguard/wg0.key; wg pubkey < /etc/wireguard/wg0.key > /etc/wireguard/wg0.pub'
    sudo install -m 600 /var/deploy/soda_scs_manager_deployment/00_custom_configs/wireguard/prime-wg0.conf.example /etc/wireguard/wg0.conf
    sudoedit /etc/wireguard/wg0.conf    # öffentlicher Schlüssel des Arbeitsrechners aus Schritt 3
    sudo systemctl enable --now wg-quick@wg0
    ```

3. Arbeitsrechner: der Client, aus `00_custom_configs/wireguard/client-wg-prime.conf.example`.

    ```bash
    sudo sh -c 'umask 077; [ -e /etc/wireguard/wg-prime.key ] || wg genkey > /etc/wireguard/wg-prime.key; wg pubkey < /etc/wireguard/wg-prime.key'
    sudo install -m 600 client-wg-prime.conf.example /etc/wireguard/wg-prime.conf
    sudoedit /etc/wireguard/wg-prime.conf    # öffentlicher Schlüssel und öffentliche Adresse von Prime
    sudo systemctl enable --now wg-quick@wg-prime
    ping -c3 10.14.14.1
    ssh <Admin-User>@10.14.14.1 true
    ```

    Klappt das, in `~/.ssh/config` `prime` (Dev-Host) und deinen Admin-Alias (Arbeitsrechner) auf `HostName 10.14.14.1` stellen.

4. Prime: `from=` an jedem Schlüssel in `~/.ssh/authorized_keys` des Admin- und des Deploy-Users, mit Rücksetzer:

    ```bash
    cp ~/.ssh/authorized_keys ~/.ssh/authorized_keys.pre-vpn
    echo "cp ~/.ssh/authorized_keys.pre-vpn ~/.ssh/authorized_keys" | at now + 10 min
    ```

    ```
    from="10.14.14.2" ssh-ed25519 AAAA… admin
    from="10.14.14.2",restrict,command="/usr/local/bin/scs-prime-remote" ssh-ed25519 AAAA… scs-prime-remote
    ```

    In einer neuen Sitzung testen (`ssh <Admin-Alias> true`; auf dem Dev-Host `ssh prime help`), dann den Job löschen.

5. Prime: Anmeldungen nur aus dem Tunnel, mit Rücksetzer. Erst, wenn jeder Account, der sich per SSH anmeldet, seinen eigenen Peer hat und durch den Tunnel hineinkommt (siehe „Weiterer Benutzer“ unten); alle anderen sind ab hier ausgesperrt. Trag jeden dieser Accounts ein:

    ```bash
    printf '%s\n' 'PermitRootLogin no' 'AuthorizedKeysFile .ssh/authorized_keys' 'AllowUsers <Admin-User>@10.14.14.0/24 <Deploy-User>@10.14.14.0/24' | sudo tee /etc/ssh/sshd_config.d/10-wireguard-only.conf
    sudo sshd -t
    echo 'rm -f /etc/ssh/sshd_config.d/10-wireguard-only.conf; systemctl try-reload-or-restart ssh' | sudo at now + 10 min
    sudo systemctl try-reload-or-restart ssh
    ```

    In einer neuen Sitzung durch den Tunnel testen (`ssh <Admin-Alias> true`; auf dem Dev-Host `ssh prime help`) und von außen: `ssh <Admin-User>@<öffentliche Adresse von Prime> true` muss mit `Permission denied` enden. Dann den Job löschen.

    Danach Port 22 von außen schließen, mit der SSH-Sperre aus `00_custom_configs/wireguard/` und Rücksetzer:

    ```bash
    cd /var/deploy/soda_scs_manager_deployment/00_custom_configs/wireguard
    sudo install -d /etc/nftables.d
    sudo install -m 644 ssh-wireguard-only.nft /etc/nftables.d/
    sudo install -m 644 ssh-wireguard-only.service /etc/systemd/system/
    sudo nft -c -f /etc/nftables.d/ssh-wireguard-only.nft    # Syntaxprüfung, ändert nichts
    echo 'systemctl disable --now ssh-wireguard-only' | sudo at now + 10 min
    sudo systemctl daemon-reload
    sudo systemctl enable --now ssh-wireguard-only
    ```

    Offene Sitzungen durch den Tunnel laufen weiter. In einer neuen Sitzung durch den Tunnel testen und von außen: `ssh -o ConnectTimeout=5 <Admin-User>@<öffentliche Adresse von Prime>` muss in den Timeout laufen. Dann den Job löschen.

6. Prime: `sudo bash 01_scripts/global/prime-access-check.bash` prüft sshd, sein `AllowUsers` und die einzige Schlüsseldatei, die SSH-Sperre, die Host-Firewall, die WireGuard-Unit und ihre Unabhängigkeit von Docker, `from=` an jedem Schlüssel und das lokale Passwort; bei einem Fehler Exit-Code 1. `--user <Deploy-User>` prüft die Schlüssel dieses Users.
7. Neustart-Test, im Wartungsfenster (der Stack steht kurz): `sudo reboot`, danach `ssh <Admin-Alias>` durch den Tunnel und noch einmal das Prüfskript. Den Docker-Daemon zum Testen nicht anhalten: Das Prüfskript belegt, dass `wg-quick@wg0` nicht von ihm abhängt.

**Weiterer Benutzer.** Jede Person und jedes Gerät bekommt einen eigenen Peer: eigene Tunnel-Adresse und eigenes Schlüsselpaar, nie geteilt. `scs-wg-peer` auf Prime erledigt den WireGuard-Teil; einmal installieren, root-eigen wie den Wrapper:

```bash
sudo install -o root -g root -m 755 \
  /var/deploy/soda_scs_manager_deployment/01_scripts/global/wg-peer.bash /usr/local/sbin/scs-wg-peer
sudo apt install zip qrencode    # optional: zip statt tar.gz, ein QR-Code für die Handy-Apps
```

1. Prime: `sudo scs-wg-peer add <Login>` (ein zweites Gerät: `sudo scs-wg-peer add <Login>-laptop --user <Login>`). Das Skript nimmt die nächste freie Adresse, trägt den Peer im laufenden Betrieb (ohne Tunnel-Neustart) und mit Preshared Key in `wg0.conf` ein, ergänzt `<Login>@10.14.14.0/24` in `AllowUsers`, sobald es diese Datei gibt, und legt eine Zip mit `wg-prime.conf`, `wg-prime.png` und `LIESMICH-README.txt` (Einrichtung je System, Test mit dem Fingerabdruck des Host-Schlüssels, was bei Verlust zu tun ist) in `/root/wg-peers/` ab.
2. Die Zip enthält den privaten Schlüssel des Geräts: persönlich oder über einen Ende-zu-Ende-verschlüsselten Messenger übergeben, nie per einfacher Mail, danach auf Prime löschen (`sudo rm /root/wg-peers/<Datei>`).
3. Prime: `from="10.14.14.<n>"` vor die Schlüssel des Benutzers in seiner `authorized_keys` (mehrere Geräte: `from="10.14.14.3,10.14.14.6"`).
4. Der Benutzer importiert `wg-prime.conf` (WireGuard-App: „Tunnel aus Datei importieren“ oder QR-Code scannen; Linux: nach `/etc/wireguard/`, dann `sudo systemctl enable --now wg-quick@wg-prime`) und ruft `ssh <Login>@10.14.14.1` auf. `sudo scs-wg-peer list` zeigt den letzten Handshake.

Gerät entfernen: `sudo scs-wg-peer remove <Name>` (im laufenden Betrieb, aus `wg0.conf` und aus `AllowUsers`, wenn es das letzte Gerät des Logins war), danach seine Adresse aus `from=`.

**Wenn etwas ausfällt.**

| Lage | Weg hinein |
|---|---|
| Docker-Daemon ausgefallen | Tunnel und sshd hängen nicht daran: `ssh <Admin-Alias>`, dann `sudo journalctl -u docker -b` |
| Tunnel tot (Unit, Schlüssel, Port) | Konsole des Hosters: `sudo systemctl status wg-quick@wg0`, `sudo wg show`, `sudo journalctl -u wg-quick@wg0 -b` |
| `AllowUsers` sperrt dich aus | Konsole des Hosters: `sudo rm /etc/ssh/sshd_config.d/10-wireguard-only.conf`, `sudo systemctl try-reload-or-restart ssh` |
| SSH-Sperre sperrt dich aus | Konsole des Hosters: `sudo systemctl disable --now ssh-wireguard-only` |
| Host-Firewall sperrt dich aus | Konsole des Hosters: `sudo systemctl disable --now host-firewall` |
| sshd startet nicht | Konsole des Hosters: `sudo sshd -t`, `sudo journalctl -u ssh -b` |
| Kein Konsolen-Login (Passwort vergessen) | Rescue-System des Hosters: Platte einhängen, `/etc/shadow`, `authorized_keys`, die sshd-Konfiguration reparieren oder die Unit der SSH-Sperre entfernen |
| Deine öffentliche Adresse hat sich geändert | nichts zu tun: Der Client wählt sich ein, `from=` prüft die Tunnel-Adresse |

### Host-Firewall

Dev und Prime haben dieselbe Host-Firewall: die nftables-Tabelle `inet host_firewall` aus `00_custom_configs/host-firewall/`, geladen von `host-firewall.service` beim Booten, vor dem Netzwerk und vor Docker. Sie ist eine eigene Tabelle wie die SSH-Sperre: Dockers Tabellen bleiben unberührt, ein Docker-Neustart behält beide, und die Firewall braucht Docker nicht. Kein `nftables.service`: Dessen `/etc/nftables.conf` beginnt mit `flush ruleset` und würde auch Dockers Regeln löschen.

| Kette | Regel |
|---|---|
| input (Standard: verwerfen) | erlaubt: `lo`, bestehende Verbindungen, `wg0`, die Docker-Bridges (`docker0`, `br-*`: Container erreichen Keycloak über `host-gateway`), ICMP und ICMPv6, TCP 22 (auf Prime verwirft die SSH-Sperre es danach außerhalb von `wg0`), TCP 80/443, UDP 51820, DHCP-Antworten |
| forward | eine Verbindung von außen, die Docker an einen veröffentlichten Port weiterleitet, kommt nur durch, wenn ihr ursprünglicher Port 80 oder 443 ist (Set `public_tcp`); jeder andere veröffentlichte Port (etwa `0.0.0.0:8080` in einer Compose-Datei) ist von außen nicht erreichbar. Ausnahmen für eine Adresse und einen Port von außen gehören ins Set `forward_allow_v4` (heute: die Cloudron hinter `zsoda.de` und `sammlungen.io`, die mangels Wildcard-DNS auf den Varnish der Projekt-Website auf 3099 weiterleitet). Container, Tunnel und der Host selbst erreichen weiter jeden Port |

Ein neuer Host-Dienst, der von außen erreichbar sein muss, braucht zuerst eine Regel in `host-firewall.nft`.

Auf Prime in drei Schritten einspielen, durch den Tunnel, mit einer zweiten offenen Sitzung die ganze Zeit (dev hat kein `at`: dort nur die `systemd-run`-Zeile).

1. Probelauf: dieselben Regeln, aber nichts wird verworfen; was die Firewall verwerfen *würde*, landet im Kernel-Log.

    ```bash
    cd /var/deploy/soda_scs_manager_deployment/00_custom_configs/host-firewall
    sudo install -d /etc/nftables.d
    sudo install -m 644 host-firewall.nft /etc/nftables.d/
    sudo install -m 644 host-firewall.service /etc/systemd/system/
    sudo nft -c -f /etc/nftables.d/host-firewall.nft    # Syntaxprüfung, ändert nichts
    sed -e 's/policy drop;/policy accept;/' -e 's/^\( *\)ct status dnat drop$/\1ct status dnat counter/' \
      /etc/nftables.d/host-firewall.nft | sudo nft -f -
    ```

    Mindestens 30 Minuten warten, die Seiten und SSH wie gewohnt nutzen, dann `sudo journalctl -k --since "-30min" | grep 'host-firewall .* drop:'`. Jede Zeile ist ein Paket, das verworfen worden wäre. Erwartet: nur Scans von unbekannten Adressen. Eine Zeile mit UDP 51820, `IN=wg0`, deiner eigenen Adresse oder einem Dienst, den ihr braucht: hier aufhören (`sudo nft delete table inet host_firewall`) und die Regeln korrigieren.

2. Einschalten, mit zwei unabhängigen Rollbacks (`at` und ein systemd-Timer: einer reicht zum Zurücknehmen):

    ```bash
    echo 'systemctl disable --now host-firewall' | sudo at now + 10 min
    sudo systemd-run --on-active=15min --unit=host-firewall-rollback /usr/bin/systemctl disable --now host-firewall
    sudo systemctl daemon-reload
    sudo systemctl enable --now host-firewall
    ```

3. Testen in einer **neuen** Sitzung durch den Tunnel, die Seiten im Browser mit Keycloak-Login und von außen einen veröffentlichten Port außer 80/443 (er muss in einen Timeout laufen); `sudo bash 01_scripts/global/prime-access-check.bash` (sein Abschnitt „Host firewall“ prüft, dass UDP 51820, `wg0` und Port 22 erlaubt bleiben). Erst dann beide Rollbacks aufheben: `sudo atq`, `sudo atrm <n>`, `sudo systemctl stop host-firewall-rollback.timer`.

Verworfene Pakete stehen im Kernel-Log (einige pro Minute): `sudo journalctl -k | grep 'host-firewall .* drop:'`. Nach einer Änderung an `host-firewall.nft`: dieselben drei Schritte (Schritt 1 mit der neuen Datei).

## Weg A: Deployment und Submodule

Das gilt für JupyterHub, Nextcloud, Keycloak, OpenGDB, WebProtégé, Voyager, Health und für Compose, Overrides und Skripte im Deployment. Auch für den `scs-manager-stack`, solange sich nur dessen Compose ändert und nicht Modul, Theme oder Seiten.

### 1. Auf Dev pushen, von innen nach außen

Im Repo committen und pushen, in dem die Dateien liegen. Liegt das Repo in einem Submodule, danach im darüberliegenden Repo den neuen Zeiger committen und pushen. Die Kette endet im Deployment auf `main`.

JupyterHub:

```bash
cd /var/www/deploy/soda_scs_manager_deployment/jupyterhub
git push
cd /var/www/deploy/soda_scs_manager_deployment
git add jupyterhub
git commit -m "Point JupyterHub at the hub change."
git push origin main
```

Dieselbe Kette für `keycloak`, `scs-nextcloud-stack`, `open_gdb`, `webprotege`, `scs-health`, `scs-voyager`, `scs-project-website-stack` und `scs-manager-stack`.

Die Nextcloud-App `scs_manager_integration` ist ein Submodule von `scs-nextcloud-stack`. Zuerst die App pushen, dann den Zeiger im Nextcloud-Stack, dann den Zeiger im Deployment.

Liegt die Änderung nur im Deployment (`docker-compose.yml`, `00_custom_configs/`, `01_scripts/`), reicht der Push von `main`.

### 2. Auf Prime auschecken

`start.sh` führt auch `git pull` und `git submodule update --init --recursive` aus, wiederholt danach aber die ganze Einrichtung. Für dieses Update die beiden Befehle einzeln:

```bash
cd /var/deploy/soda_scs_manager_deployment
git pull
git submodule update --init --recursive
```

Compose liest die Overrides von JupyterHub, Keycloak, Nextcloud, OpenGDB, WebProtégé, Health und Voyager direkt aus `00_custom_configs/`. Für den SCS Manager liest es die gitignorierte Kopie im Stack. Nach einer Änderung an der Quelle die Kopie ersetzen:

```bash
cp 00_custom_configs/scs-manager-stack/docker/docker-compose.override.yml scs-manager-stack/docker-compose.override.yml
```

Haben sich Unit-Dateien unter `01_scripts/global/` geändert, sie neu nach `/etc/systemd/system/` kopieren und `systemctl daemon-reload` ausführen. Die Befehle stehen in [Pre-start steps](../initial-setup/pre-start-steps.md#host-preparation-once-per-host-before-startsh).

### 3. Die betroffenen Container neu erzeugen

Ein `git pull` ändert einen laufenden Container nicht. `docker restart` lädt kein neues Image und keinen neuen Build.

| Geändert | Befehl auf Prime |
| --- | --- |
| JupyterHub | `docker compose up -d --build jupyterhub--jupyterhub--app` |
| Notebook-Image | `docker compose build jupyterhub--spawner--builder` |
| Nextcloud, gleicher Versionsstand | `docker compose up -d nextcloud--nextcloud--app` |
| Nextcloud-App `scs_manager_integration` | `docker compose up -d nextcloud--nextcloud--app` |
| OnlyOffice | `docker compose pull nextcloud--ods--app && docker compose up -d nextcloud--ods--app` |
| Keycloak | `docker compose up -d --build keycloak--keycloak--app` |
| WebProtégé | `docker compose up -d --build webprotege--webprotege--app` |
| Health | `docker compose up -d --build health--health--app` |
| Voyager | `docker compose up -d --build voyager--voyager--app` |
| OpenGDB | `docker compose up -d --build` mit dem geänderten Container (`opengdb--nginx--edge`, `opengdb--rdf4j--db`, `opengdb--authproxy--proxy`, `opengdb--outproxy--proxy`) |
| Traefik, MariaDB, Portainer, nur neues Image-Tag | `docker compose pull <container> && docker compose up -d <container>` |
| SCS-Manager-Compose, ohne Modul, Theme oder Seiten | `docker compose up -d manager--drupal--app` |

Wechselt die Nextcloud-Version, zuerst sichern und danach die Repair-Schritte aus [Updates](updates.md#nextcloud-aktualisieren) ausführen. Ein Recreate mitten in der Migration abbrechen lässt die Instanz in Maintenance.

### Die Projekt-Website bleibt außen vor

Auf Prime wird die Projekt-Website (`scs-project-website-stack`) von Hand betrieben und gehört nicht zu diesem Weg: Ihre Override-Kopie auf Prime weicht absichtlich von `00_custom_configs/` ab (eigener Build, Bind-Mounts, die Datenbank `scs--database`, Port 3099 für den externen Proxy). `update-stack.bash --prime` kopiert dieses Override nicht und erzeugt keinen Website-Container neu. Änderungen an der Website direkt auf Prime vornehmen. Ihr öffentlicher `www`-Name wird von Traefik in der `docker-compose.yml` im Wurzelverzeichnis umgeleitet, nicht vom Website-Stack.

## Weg B: SCS Manager, Modul, Theme und Seiten

Dev bindet Modul und Theme aus den Checkouts. Prime startet die Kopien aus dem Production-Image. Ein Push von Modul oder Theme allein ändert Prime nicht.

Reihenfolge: Seiten packen, Theme pushen, Modul releasen, Image taggen, auf Prime ziehen. Einen Schritt weglassen, dessen Baum sich nicht geändert hat.

### 1. Seiten nach `content/sync` packen

Die Startseite, die Abschnitte und die Menüs liegen als YAML im Theme `scs_custom_theme`, Verzeichnis `content/sync`. `content/manifest.yml` listet die Inhaltstypen, Node-UUIDs und Menüs. Der Export liest diese Entitäten aus der laufenden Dev-Site und schreibt die YAML-Dateien neu. Der Import auf Prime legt Entitäten mit bekannter UUID an oder aktualisiert sie.

Dev muss laufen, der Export geht per Drush in `manager--drupal--app`.

```bash
cd /var/www/deploy/soda_scs_manager_deployment/scs-manager-stack/volumes/drupal-root/web/themes/custom/scs_custom_theme
./content/export-content.bash
git status
git add content/sync content/manifest.yml
git commit -m "Update the shipped home page and legal pages."
git push origin main
```

### 2. Theme pushen

Der Image-Bau klont `scs_custom_theme` von Branch `main`. Commits, die nicht auf diesem Branch liegen, fehlen im Image. Das Styling der Manager-Oberfläche liegt in `scs_custom_theme` (`assets/scss/manager/`), nicht im Modul: Braucht ein Modul-Release neue Styles, muss das Theme vorher auf `main` sein. Schritt 1 hat `scs_custom_theme` schon gepusht, wenn sich nur die Seiten geändert haben.

```bash
cd /var/www/deploy/soda_scs_manager_deployment/scs-manager-stack/volumes/drupal-root/web/themes/custom/scs_custom_theme
git push origin main
```

### 3. Modul releasen

Der Production-Bau installiert `drupal/soda_scs_manager` mit `^4.3` von Drupal.org. Der Branch `4.x` allein ist nicht im Production-Image.

Vor dem Tag den Abschnitt `[Unreleased]` in `CHANGELOG.md` in die neue Version schieben. `4.1.1` durch den nächsten Tag ersetzen, höher als der letzte (`git tag -l '4.*' --sort=-v:refname | head -1`). `origin` ist `git.drupal.org`. Ein Tag nur auf dem GitHub-Fork reicht nicht.

```bash
cd /var/www/deploy/soda_scs_manager_deployment/scs-manager-stack/volumes/drupal-root/web/modules/custom/soda_scs_manager
git push origin 4.x
git tag 4.1.1
git push origin 4.1.1
```

Warten, bis das Release unter [soda_scs_manager releases](https://www.drupal.org/project/soda_scs_manager/releases) steht.

### 4. Image taggen

`git tag -l '3.*' --sort=-v:refname | head -1` im Image-Repo zeigt den letzten Tag. Ein Push von `main` veröffentlicht nur `:main`. Prime pinnt den Major-Tag `3`. Ein Versions-Tag wie `3.3.5` setzt `3.3.5`, `3.3` und `3`.

```bash
cd /var/www/deploy/soda_scs_manager_deployment/repos/scs-manager-image
git push origin main
git tag 3.3.5
git push origin 3.3.5
```

Warten, bis [Publish SCS Manager Docker Images](https://github.com/soda-collections-objects-data-literacy/scs-manager-image/actions) grün ist. `3.3.5` durch den nächsten Tag ersetzen.

Die Vorgabe `^4.3` nur in `repos/scs-manager-image/.github/workflows/build-image.yml` ändern, wenn sich die Zeile selbst ändert (`SODA_SCS_MANAGER_VERSION`, `SODA_SCS_MANAGER_DEV_VERSION`, `SCS_CUSTOM_THEME_REF`). Diese Datei vor dem Tag committen und mit pushen.

### 5. Auf Prime das Image starten

Zuerst [Weg A, Schritt 2](#2-auf-prime-auschecken), wenn sich auch das Deployment geändert hat.

`SCS_MANAGER_MODE` bleibt `production`. `SCS_MANAGER_IMAGE_VERSION` bleibt `3`. Der Tag zeigt auf das neueste Release der Major-Version 3. Nur ein neues Major (4.0) ändert die Zeile. Zum Zurückrollen die volle Version eintragen, zum Beispiel `3.3.4`.

Diese Mount-Ziele dürfen nicht erscheinen. Ein Bind-Mount verdeckt Theme und Modul aus dem Image.

```bash
cd /var/deploy/soda_scs_manager_deployment
docker inspect manager--drupal--app --format '{{range .Mounts}}{{.Destination}}{{"\n"}}{{end}}' | grep -E 'scs_custom_theme|soda_scs_manager' || echo "no theme or module bind mount"
docker compose pull manager--drupal--app
docker compose up -d manager--drupal--app
docker compose logs -f manager--drupal--app
```

Die Logs offen lassen, bis nginx läuft. Dann diese Zeilen suchen:

- `Package set changed` — `drush updatedb -y` und `drush cr` sind gelaufen. Auf einer bestehenden Site gibt es kein `drush config:import`.
- `Shipped content changed` — `content/import.php` ist gelaufen. Entitäten mit bekannter UUID werden aktualisiert. Neue UUIDs werden angelegt.
- `ERROR:` — dieser Schritt hat seinen Fingerabdruck nicht geschrieben. Das nächste `docker compose up -d manager--drupal--app` versucht es erneut.

Ein Start ohne `Package set changed` und ohne `Shipped content changed` hat beide Fingerabdrücke unverändert gefunden und nichts getan.

#### Wenn Prime noch die Bind-Mounts hat

Prime kann Modul und Theme noch aus Host-Checkouts einbinden, so wie Dev. Dann ändert ein neues Image nichts, `drush scs:check` fehlt womöglich, und ausgemusterte Themes bleiben aktiv. `update-stack.bash --prime --check` meldet das als `SCS Manager image: SKIPPED`. Die Mounts stehen in der gitignorierten Kopie `scs-manager-stack/docker-compose.override.yml`, nicht in der Quelle unter `00_custom_configs/`.

**1. Prüfen, dass das Image nicht älter ist als die Site.** Jede Update-Hook-Nummer, die die Datenbank kennt, muss es im Image geben. Das Image darf mehr haben; die laufen beim Start.

```bash
cd /var/deploy/soda_scs_manager_deployment
IMAGE=ghcr.io/soda-collections-objects-data-literacy/scs-manager-image-production:3
docker pull -q "$IMAGE"
# Schema-Version der Site
docker exec manager--drupal--app drush ev "echo \Drupal::service('update.update_hook_registry')->getInstalledVersion('soda_scs_manager');"; echo
# Modulversion und neuester Update-Hook im Image
docker run --rm --entrypoint sh "$IMAGE" -c 'd=/opt/drupal/web/modules/contrib/soda_scs_manager; grep -m1 "^version" $d/*.info.yml; grep -oE "^function soda_scs_manager_update_[0-9]+" $d/soda_scs_manager.install | grep -oE "[0-9]+$" | sort -n | tail -1'
```

Ist der neueste Hook im Image kleiner als die Schema-Version, hier aufhören: erst das Modul releasen und das Image taggen (Schritt 3 und 4).

**2. Sichern, was es nur auf Prime gibt.** Nicht committete Änderungen in den Host-Checkouts sind weg, sobald das Image läuft. Sie sichern, auf Dev einspielen und mit dem nächsten Release ausliefern.

```bash
BACKUP=/srv/backups/pre-update/$(date +%Y%m%d_%H%M%S)-manual; mkdir -p "$BACKUP"
M=scs-manager-stack/volumes/drupal-root/web/modules/custom/soda_scs_manager
git -C "$M" status --short
git -C "$M" diff > "$BACKUP/soda_scs_manager-prime-local.patch"
cp scs-manager-stack/docker-compose.override.yml "$BACKUP/scs-manager-stack.docker-compose.override.yml"
```

Dasselbe für die Theme-Checkouts unter `…/web/themes/custom/`.

**3. Mounts entfernen und dem Major-Tag folgen.** Unterscheidet sich die Kopie von der Quelle nur durch die beiden Mount-Zeilen (`diff scs-manager-stack/docker-compose.override.yml 00_custom_configs/scs-manager-stack/docker/docker-compose.override.yml`), die Quelle darüberkopieren. Sonst die beiden Zeilen von Hand löschen.

```bash
cp 00_custom_configs/scs-manager-stack/docker/docker-compose.override.yml scs-manager-stack/docker-compose.override.yml
sed -i 's/^SCS_MANAGER_IMAGE_VERSION=.*/SCS_MANAGER_IMAGE_VERSION=3/' .env
./01_scripts/global/update-stack.bash --prime --check   # jetzt: "docker compose pull manager--drupal--app"
./01_scripts/global/update-stack.bash --prime --apply
```

Das Skript sichert zuerst alle Datenbanken und erzeugt dann den Manager neu. Zu erwarten sind `Package set changed` (die neuen Update-Hooks laufen, ein ausgemustertes Theme wird deinstalliert) und meist `Shipped content changed`. Danach müssen `drush scs:check --problems` und die Theme-Prüfung grün sein. Zeigt ein Host-Timer direkt nach dem Start `never ran`, seinen nächsten Lauf abwarten: Ein Heartbeat während des Neustarts geht verloren.

Danach Theme-Checkouts löschen, die der CHANGELOG ausmustert, zum Beispiel `…/web/themes/custom/soda_scs_manager_theme`, sobald `git status` und `git log --branches --not --remotes` nichts Lokales zeigen.

**4. Zurück, wenn der Manager nicht hochkommt.**

```bash
cp "$BACKUP/scs-manager-stack.docker-compose.override.yml" scs-manager-stack/docker-compose.override.yml
sed -i 's/^SCS_MANAGER_IMAGE_VERSION=.*/SCS_MANAGER_IMAGE_VERSION=3.3.1/' .env   # die Version, die vorher lief
docker compose up -d manager--drupal--app
```

Sind die Datenbank-Updates schon gelaufen, passt das alte Modul womöglich nicht zum neuen Schema. Dann zusätzlich den Dump zurückspielen, den `--prime --apply` nach `/srv/backups/pre-update/<Zeitstempel>/all-databases.sql.gz` geschrieben hat, mit allen schreibenden Containern gestoppt.

### Was auf Prime liegen bleibt

| Kommt aus dem Image | Bleibt |
| --- | --- |
| Composer-Packages, einschließlich `drupal/soda_scs_manager` mit der Vorgabe aus dem Image | `soda_scs_manager.settings`, OpenID, Rollen, Benutzer, Projekte und jede andere Config, die schon auf der Site liegt |
| Seiten und Menülinks in `scs_custom_theme/content/sync` | Die Startseite, außer sie steht noch auf `/node` |

Theme-Config, die es noch nicht gibt (die Inhaltstypen der Startseite), wird installiert. Config-Namen, die schon existieren, werden nicht ersetzt.

`SODA_SCS_MANAGER_VERSION` in der Deployment-`.env` wird beim Containerstart nicht gelesen. Compose wählt das Image nur über `SCS_MANAGER_MODE` und `SCS_MANAGER_IMAGE_VERSION`.
