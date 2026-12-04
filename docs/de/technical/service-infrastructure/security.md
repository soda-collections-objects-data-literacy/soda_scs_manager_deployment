# Sicherheit

Was den SCS-Host (Prime) schützt, und wogegen. Einrichtung und Rollout stehen
in [Änderungen von Dev auf Prime bringen](../maintenance/dev-to-prime.md);
diese Seite beschreibt nur die Maßnahmen.

## Überblick

| Maßnahme | Schützt gegen |
|---|---|
| [VPN (WireGuard)](#vpn-wireguard) | SSH aus dem Internet erreichbar: Passwort-Raten, ein gestohlener Schlüssel, der von überall benutzt wird, Angriffe auf sshd selbst |
| [Host-Firewall](#host-firewall) | Dienste, die versehentlich offen sind: ein Container-Port, der auf allen Adressen veröffentlicht ist, ein neuer Dienst auf dem Host |
| [Eingeschränkter Deploy-Schlüssel](#eingeschrankter-deploy-schlussel) | ein gestohlener oder missbrauchter Deploy-Schlüssel oder ein kompromittierter Dev-Host, der Prime übernimmt |
| [Reverse Proxy (Traefik)](#reverse-proxy-traefik) | unverschlüsselter Verkehr, Anfragefluten und automatisierter Missbrauch, Admin-Werkzeuge ohne Login |
| [dev-manager auf Prime](#dev-manager-auf-prime) | der Entwicklungs-Manager und sein Admin-Konto ohne Login erreichbar, Frontend-Tests, die Produktion oder echte Dienste berühren |
| [Notzugang und Prüfungen](#notzugang-und-prufungen) | dass sich die Admins durch eine der Maßnahmen oben selbst aussperren |

## VPN (WireGuard)

**Was es gibt**

- Einen WireGuard-Hub auf Prime (`wg0`, `10.14.14.1/24`, UDP 51820). Jede
  Admin-Person hat einen eigenen Peer mit fester Tunneladresse; Peers werden
  auf Prime mit `scs-wg-peer` angelegt und entfernt.
- sshd nimmt Logins nur aus dem Tunnel an (`AllowUsers <user>@10.14.14.0/24`),
  nur mit Schlüssel, nie als root, und liest Schlüssel nur aus
  `~/.ssh/authorized_keys`.
- Ein SSH-Wächter (nftables-Tabelle `ssh_wireguard_only`) verwirft Port 22 auf
  jeder Schnittstelle außer dem Tunnel.
- Jeder Schlüssel in `authorized_keys` trägt `from=` mit einer Tunneladresse.

**Schützt gegen**

- Scans und das Raten von Passwörtern oder Schlüsseln auf Port 22: aus dem
  Internet antwortet Port 22 gar nicht.
- Einen kopierten privaten Schlüssel: Er wirkt nur aus dem Tunnel, und dafür
  braucht ein Angreifer zusätzlich den WireGuard-Schlüssel dieser Person.
- Einen Fehler in einer Schicht: sshd-Regeln, SSH-Wächter und `from=` sperren
  den Zugang von außen jeweils für sich.

WireGuard und sshd hängen nicht von Docker ab; der Zugang funktioniert also
auch, wenn der Docker-Daemon steht.

Details: [Zugang per WireGuard](../maintenance/dev-to-prime.md#zugang-per-wireguard).

## Host-Firewall

**Was es gibt**

- Eine nftables-Tabelle `host_firewall`, beim Booten vor dem Netz und vor
  Docker geladen. Es ist eine eigene Tabelle: Dockers Regeln bleiben
  unberührt, und ein Docker-Neustart entfernt sie nicht.
- Eingehend (input), Standard verwerfen. Von außen offen: HTTP und HTTPS
  (80, 443), WireGuard (UDP 51820) und SSH (Port 22, den der SSH-Wächter auf
  den Tunnel beschränkt). Tunnel, Container und der Host selbst sind nicht
  eingeschränkt.
- An Container weitergeleitet (forward): Ein Port, den ein Container
  veröffentlicht, ist von außen nur erreichbar, wenn der ursprüngliche Port 80
  oder 443 ist. Ausnahmen für eine Adresse und einen Port von außen stehen im
  Set `forward_allow_v4`; heute nur der externe Proxy, der die öffentliche
  Projekt-Website ausliefert (er holt sie vom Varnish der Website auf Port 3099).
- Einige verworfene Pakete pro Minute landen im Kernel-Log
  (`host-firewall input drop:` / `host-firewall forward drop:`).

**Schützt gegen**

- Einen versehentlich veröffentlichten Container-Port (`ports: "8080:80"`
  bindet an alle Adressen, und Docker öffnet ihn in seinen eigenen Regeln):
  Von außen bleibt er zu.
- Einen Dienst auf dem Host, der auf allen Adressen lauscht (eine Datenbank,
  ein Debug-Port, ein neues Werkzeug): Er ist von außen nicht erreichbar.
- Das Umgehen von Traefik: Von außen erreicht man Dienste nur über Traefik
  auf 80/443, also gelten dessen TLS, Ratenbegrenzung und Logins.

Details: [Host-Firewall](../maintenance/dev-to-prime.md#host-firewall).

## Eingeschränkter Deploy-Schlüssel

**Was es gibt**

- `/prime-deploy` läuft auf dem Dev-Host über `ssh prime` mit einem eigenen
  Schlüssel. Auf Prime darf dieser nur einen festen Wrapper aufrufen
  (`scs-prime-remote`): eine Liste von Befehlen wie `check`, `apply`, `status`,
  `logs`, jedes Argument geprüft. Keine Shell, kein `sudo`, kein freier
  `docker`-Aufruf, keine Weiterleitung; nur von der Tunneladresse des Dev-Hosts.
- Der Wrapper ist eine Kopie, die root gehört: Ein `git pull` auf Prime ändert
  nicht, was der Schlüssel darf.
- Auf Prime liegt kein privater Schlüssel; git auf Prime liest GitHub über HTTPS.

**Schützt gegen**

- Einen kompromittierten Dev-Host oder einen geleakten Deploy-Schlüssel: Im
  schlimmsten Fall läuft das Update und Logs werden gelesen, aber es gibt keine
  Shell und kein root auf Prime.
- Prime als Sprungbrett zu anderen Systemen: Dort liegt kein Schlüssel, den man
  stehlen könnte.

Details: [Prime von Dev aus steuern](../maintenance/dev-to-prime.md#prime-von-dev-aus-steuern).

## Reverse Proxy (Traefik)

**Was es gibt**

- HTTP wird auf HTTPS umgeleitet; Zertifikate kommen von Let's Encrypt.
- Nur Container mit `traefik.enable=true` bekommen eine Route
  (`exposedbydefault=false`).
- Ratenbegrenzung pro Quelladresse: im Manager, auf der Projekt-Website und
  weiteren Weboberflächen (`rate-limit-high`), mit eigenen, höheren Grenzen
  für Keycloak und OnlyOffice.
- Login vor Admin-Werkzeugen: Die Datenbank-Verwaltung (phpMyAdmin) und die
  technische Dokumentation liegen hinter einem Keycloak-Login (Forward Auth),
  das Traefik-Dashboard hinter einem Passwort.
- Interne Routen der Projekt-Website nehmen nur private Adressen an.

**Schützt gegen**

- Mitlesen und Verändern unterwegs: Jeder Dienst läuft nur über HTTPS.
- Anfragefluten und automatisierten Missbrauch einzelner Adressen.
- Admin-Werkzeuge, die ohne Login erreichbar sind.

Details: [Traefik labels and commands](../knowledge-base/traefik-labels-and-commands.md),
die Middlewares in der `docker-compose.yml` im Wurzelverzeichnis.

## dev-manager auf Prime

**Was es gibt**

- Einen zweiten, abgeschotteten SCS Manager für die Frontend-Arbeit ([dev-manager](../initial-setup/dev-manager.md#auf-prime)): eigene Datenbank, eigenes Redis, eigene Volumes und Code-Klone, keine Zugangsdaten für irgendeinen Dienst.
- Einen Keycloak-Login davor (oauth2-proxy): Nur die dafür genannten Realm-Rollen kommen durch (eine Rolle `dev-manager` für die Entwicklerinnen und Entwickler, die so keine Admin-Rechte brauchen), danach der Drupal-Login. Unter einem öffentlichen Namen startet das Skript ihn nicht ohne diesen Login.

**Schützt gegen**

- Dass das Development-Image (Debug-Ausgaben, keine Caches) und sein Admin-Konto ohne Login im Internet stehen.
- Dass Frontend-Experimente den produktiven Manager berühren oder echte Dienste anlegen: Er hat auf beides keinen Zugriff.

## Notzugang und Prüfungen

**Was es gibt**

- Zugang am Netz vorbei über den Hoster: eine Konsolen-Anmeldung mit lokalem
  Passwort und das Rescue-System. Beides hängt nicht von SSH, Tunnel oder
  Firewall ab.
- Eine Wiederherstellungstabelle für jede Maßnahme, etwa
  `sudo systemctl disable --now host-firewall` an der Konsole: unter
  [Zugang per WireGuard](../maintenance/dev-to-prime.md#zugang-per-wireguard).
- Eine Firewall-Änderung wird zuerst in einem Probemodus geladen, der nur
  protokolliert, dann mit zwei automatischen Rollbacks eingeschaltet, die erst
  nach einem Test in einer neuen Sitzung entfernt werden.
- `01_scripts/global/prime-access-check.bash`: eine Prüfung aller Punkte oben,
  die nichts ändert (sshd, WireGuard, SSH-Wächter, Host-Firewall, Schlüssel,
  Notzugang). Auf Prime mit `sudo` nach jeder Änderung und nach einem Neustart
  ausführen.

**Schützt gegen**

- Dass sich alle durch eine falsche Regel, einen kaputten Tunnel oder einen
  verlorenen Schlüssel aussperren.
- Eine Maßnahme, die still aufgehört hat zu wirken (Unit deaktiviert, Regel
  nach einem Neustart weg).

## Nicht Teil dieser Seite

- Die Anwendungen selbst: Logins, Rollen und Rechte im SCS Manager, in
  Nextcloud, JupyterHub, WissKI und Keycloak, und deren Updates (siehe
  [Wartung](../maintenance/index.md)).
- Backups: siehe die Backup-Skripte im [Scripts-Katalog](scripts.md).
- Keine Firewall am Netzrand des Hosters und kein automatisches Sperren
  scannender Adressen; die Host-Firewall verwirft sie auf dem Host.
