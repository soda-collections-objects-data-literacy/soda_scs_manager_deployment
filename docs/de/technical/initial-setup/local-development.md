# Lokale Entwicklung (TLS)

Das Deployment erwartet öffentliche Hostnamen mit Let's-Encrypt-Zertifikaten. Auf einem Laptop oder in einer VM gibt es beides nicht. Das Profil für die lokale Entwicklung behält alle Produktionspfade bei (HTTPS, sichere Cookies, OIDC-Redirects) und ersetzt nur die Zertifikate: Eine lokale CA signiert ein Wildcard-Zertifikat, und die Container, die einander per HTTPS aufrufen, vertrauen dieser CA.

**Das Profil nie auf Prime verwenden.** Steht es nicht in `COMPOSE_FILE`, ändert sich nichts.

## Was das Profil tut

`00_custom_configs/local-tls/docker/docker-compose.local-tls.yml`:

- Traefik liefert das lokale Zertifikat als Standardzertifikat aus (File-Provider) und hat keinen ACME-Resolver, kontaktiert also Let's Encrypt nie. Jeder Router, der den Resolver `le` nennt, schreibt beim Start einmal `Router uses a nonexistent certificate resolver` ins Log; er liefert trotzdem das lokale Zertifikat aus.
- Traefik trägt jeden öffentlichen Hostnamen (`auth.`, `drive.`, `manager.` …) als Netzwerk-Alias auf `reverse-proxy`. Server-zu-Server-Aufrufe, etwa die OIDC-Token-Anfrage des Managers, erreichen Keycloak über Traefik, wie auf Prime.
- Manager, Nextcloud, JupyterHub, phpMyAdmin samt Forward-Auth-Proxy, der Docs-Proxy, Health und der rclone-Sidecar erhalten ein CA-Bundle mit der lokalen CA; WebProtégé erhält dafür einen Java-Truststore, Keycloak einen `truststore-paths`-Eintrag, der OnlyOffice Document Server `NODE_EXTRA_CA_CERTS`.

## Warum nicht `*.localhost`

curl, und damit PHP im Manager und in Nextcloud, löst `localhost` und jeden Namen `*.localhost` selbst auf die Loopback-Adresse auf, ohne DNS und ohne `/etc/hosts`. Der Manager würde sich beim Aufruf von `https://auth.scs.localhost` mit sich selbst verbinden. Stattdessen einen reservierten Namen verwenden, z. B. `SCS_BASE_DOMAIN=test` für `*.scs.test` (RFC 2606).

## Einrichten

1. In `.env`: `SCS_SUBDOMAIN=scs`, `SCS_BASE_DOMAIN=test` und alle `*_DOMAIN`-Werte unter `scs.test`.
2. CA und Zertifikat erzeugen:

   ```bash
   bash 01_scripts/global/local-tls.bash
   ```

   Die CA liegt in `local-tls-ca/` (`ca.key`, `ca.crt`; wird einmal angelegt, ist git-ignoriert und nirgends eingebunden). Die CA hat eine Namensbeschränkung: Sie kann nur Namen unter `scs.test` signieren, deshalb akzeptiert `--extra-san` nur solche Namen. In `local-tls/` (git-ignoriert, vom Profil eingebunden) schreibt das Skript eine Kopie von `ca.crt`, `scs.test.crt`/`.key`, `tls.yml`, `ca-bundle.crt` und, sobald das WebProtégé-Image gebaut ist, `webprotege-cacerts`. Nach `docker compose build` erneut ausführen, wenn das Skript wegen des WebProtégé-Images gewarnt hat. Ein `ca.key`, das eine frühere Version in `local-tls/` hinterlassen hat, wird nach `local-tls-ca/` verschoben. Auf Hosts, deren CA-Bundle nicht unter `/etc/ssl/certs/ca-certificates.crt` liegt (Fedora, RHEL), `SCS_SYSTEM_CA_BUNDLE` setzen.
3. Das Profil **zuletzt** an `COMPOSE_FILE` in `.env` anhängen:

   ```
   COMPOSE_FILE=…:00_custom_configs/local-tls/docker/docker-compose.local-tls.yml
   ```

   Einstellungen, die nur für eine Maschine gelten (z. B. kleinere MariaDB-Puffer auf einer VM mit wenig RAM), kommen danach in eine git-ignorierte `docker-compose.local.yml`.
4. `local-tls/ca.crt` im Browser oder im Betriebssystem der Maschine als vertrauenswürdig eintragen, von der aus gebrowst wird. Die Namensbeschränkung begrenzt die CA auf diese Entwicklungsdomain; `local-tls-ca/` auf der Entwicklungsmaschine lassen. Eine CA aus einer früheren Version hat diese Beschränkung nicht; das Skript warnt davor. Werden `local-tls-ca/` und `local-tls/ca.crt` gelöscht, entsteht eine neue CA, der vertraut werden muss. Dasselbe gilt nach einer Änderung von `SCS_SUBDOMAIN` oder `SCS_BASE_DOMAIN`: Dann bricht das Skript ab, weil die CA nur die alte Domain abdeckt.
5. Namensauflösung für den Browser, z. B. in `/etc/hosts`:

   ```
   <host IP> scs.test manager.scs.test auth.scs.test drive.scs.test office.scs.test webprotege.scs.test dbms.scs.test docs.scs.test health.scs.test
   ```

   `/etc/hosts` kennt keine Wildcards, daher braucht jede WissKI-Instanz eine eigene Zeile (`<instance>.scs.test` und `raw.<instance>.scs.test`), auch auf dem Entwicklungshost, weil der Manager `raw.<instance>` aus seinem Container prüft. Ein Wildcard-Resolver wie dnsmasq (`address=/scs.test/<IP of the reverse-proxy network gateway>`) erspart das. Docker leitet Namensabfragen der Container an die Nameserver in `/etc/resolv.conf` des Hosts weiter. dnsmasq muss also auf einer Nicht-Loopback-Adresse des Hosts lauschen, und diese Adresse gehört dorthin.
6. `./start.sh`, danach `docker compose build` und `docker compose up -d` wie unter [Pre-start steps](pre-start-steps.md) beschrieben.

## WissKI-Instanzen

- **Zertifikat:** Ein Wildcard deckt nur eine Ebene ab, daher braucht `raw.<instance>.scs.test` eine eigene SAN. Das Zertifikat mit einem `--extra-san` je Instanz neu ausstellen; Traefik übernimmt es ohne Neustart:

  ```bash
  bash 01_scripts/global/local-tls.bash --extra-san '*.my-wisski.scs.test'
  ```

- **CA-Vertrauen:** WissKI-Instanzen deployt Portainer, daher kann das Profil das Bundle dort nicht einbinden. Bis der Stack eine Option dafür hat (soda-collections-objects-data-literacy/wisski-base-stack#1), das Bundle nach jedem (Neu-)Anlegen der Instanz hineinkopieren: `docker cp local-tls/ca-bundle.crt <instance>--drupal:/etc/ssl/certs/ca-certificates.crt`.

## Prüfen

```bash
curl --cacert local-tls/ca.crt -o /dev/null -w '%{http_code}\n' https://manager.scs.test/user/login
docker exec manager--drupal--app curl -s -o /dev/null -w '%{http_code}\n' https://auth.scs.test/realms/main/.well-known/openid-configuration
docker logs core--traefik--edge 2>&1 | grep -ci acme
```

Erwartet: `302` (Weiterleitung zum SSO-Login), `200`, `0`.
