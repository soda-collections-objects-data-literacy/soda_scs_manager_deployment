# Keycloak and Nextcloud Integration

This guide explains how to configure Keycloak and Nextcloud to work together for Single Sign-On (SSO) and cross-service authentication. The setup supports:

- **Web login**: Users log in to Nextcloud via Keycloak (Social Login app).
- **Bearer token validation**: API requests with OIDC Bearer tokens from SCS Manager are accepted by Nextcloud (user_oidc app).
- **App password creation**: SCS Manager can create Nextcloud app passwords on behalf of users for WebDAV integration (e.g. WissKI instances).

Wave H3: `docker exec` uses `nextcloud--nextcloud--app` (`nextcloud--nextcloud` is a DNS alias only).

---

## Architecture Overview

```
┌─────────────────┐     OIDC Auth      ┌──────────────┐
│  SCS Manager    │ ◄────────────────► │   Keycloak   │
│  (Drupal)       │                    │   (IdP)      │
└────────┬────────┘                    └──────┬───────┘
         │                                    │
         │ Bearer token (aud includes          │ OIDC Auth
         │ Nextcloud client ID)                │
         ▼                                    ▼
┌─────────────────┐                    ┌──────────────┐
│   Nextcloud     │ ◄───────────────── │   Keycloak   │
│   (user_oidc)   │   Web login flow   │   (IdP)      │
└─────────────────┘                    └──────────────┘
```

---

## 1. Keycloak Configuration

### 1.1 Realm and Clients

Ensure your Keycloak realm has at least two OpenID Connect clients:

| Client | Client ID (example) | Purpose |
|--------|---------------------|---------|
| SCS Manager | `https://manager.example.com` | Drupal/SCS Manager login |
| Nextcloud | `https://drive.example.com` | Nextcloud web login and Bearer validation |

Client IDs typically match the service URL (including `https://`). Both clients must:

- Use **Standard flow** (authorization code)
- Have correct **Redirect URIs** (e.g. `https://drive.example.com/*`)
- Share the same **realm**
- Have matching **client secrets** in `.env` and Keycloak Admin

### 1.2 Audience Mapper (Required for Bearer Token Sharing)

When SCS Manager calls Nextcloud APIs with a Bearer token, that token was issued for the SCS Manager client. Nextcloud expects the token's `aud` (audience) claim to include the Nextcloud client ID. Add an **Audience** protocol mapper so SCS Manager tokens also include the Nextcloud client.

**Option A: Add to a client scope (e.g. profile)**

1. Keycloak Admin → **Realm** → **Client scopes** → **profile** (or create a custom scope)
2. **Add mapper** → **By configuration**
3. **Mapper type**: `oidc-audience-mapper`
4. **Included Client Audience**: `https://drive.example.com` (your Nextcloud client ID)
5. Enable **Add to access token** and **Add to ID token**
6. Save

Ensure the profile scope is a **default** scope for the SCS Manager client:

- **Clients** → SCS Manager → **Client scopes** → **Default client scopes** → include `profile`

**Option B: Add directly to SCS Manager client**

1. **Clients** → SCS Manager → **Client scopes** → **Add mapper** → **By configuration**
2. Same settings as above.

### 1.3 Realm Template (SCS deployment)

If using the SCS realm template (`scs-realm.json.tpl`), the **audience-nextcloud** mapper is included on the **profile** client scope (see `protocolMappers` under the `profile` scope). Re-run `01_scripts/keycloak/pre-install.sh` and re-import the realm on new deployments, or add the mapper manually in Keycloak Admin.

Example mapper definition:

```json
{
  "name": "audience-nextcloud",
  "protocol": "openid-connect",
  "protocolMapper": "oidc-audience-mapper",
  "config": {
    "included.client.audience": "https://${NEXTCLOUD_NEXTCLOUD_DOMAIN}",
    "access.token.claim": "true",
    "id.token.claim": "true"
  }
}
```

**Existing deployments:** Keycloak Admin → **Client scopes** → **profile** → **Mappers** — confirm a mapper named `audience-nextcloud` (or `Nextcloud audience`) adds `https://<your-drive-domain>` to token `aud`.

#### User profile: attributes the SCS Manager writes

The SCS Manager stores attributes on Keycloak users that the user profile does not declare (`nextcloud_login_name`, `mariadb_password`, `gid`, `picture`). Keycloak 24 and later drops undeclared attributes and still answers the update with success; the manager then finds no Nextcloud login name, the Drive is never mounted and creating a WissKI waits for the Team Folder forever. The realm template therefore sets the user profile's **unmanaged attribute policy** to `ADMIN_EDIT`: admins (and the manager's service account) can write them, users neither see nor edit them.

Realms imported before this change need it once:

```bash
docker exec keycloak--keycloak--app bash -c '
  K=/opt/keycloak/bin/kcadm.sh
  KC_CLI_PASSWORD="$KC_BOOTSTRAP_ADMIN_PASSWORD" $K config credentials --config /tmp/kcadm.config --server http://localhost:8080 --realm master \
    --user "$KC_BOOTSTRAP_ADMIN_USERNAME"
  $K get users/profile --config /tmp/kcadm.config -r main | grep unmanagedAttributePolicy \
    || $K update users/profile --config /tmp/kcadm.config -r main -s unmanagedAttributePolicy=ADMIN_EDIT
  rm -f /tmp/kcadm.config'
```

Replace `main` with your `KC_REALM`. Realms migrated from Keycloak 23 or older usually have unmanaged attributes enabled already; the `grep` leaves those alone.

#### DBMS client: `groups` scope

`dbms--forwardauth--proxy` (phpMyAdmin SSO) requests `openid profile email groups`. Without `groups` among the DBMS client's default client scopes Keycloak answers `invalid_scope` and phpMyAdmin never opens. The realm template includes it; for realms imported earlier:

```bash
docker exec keycloak--keycloak--app bash -c '
  K=/opt/keycloak/bin/kcadm.sh; C="--config /tmp/kcadm.config"
  KC_CLI_PASSWORD="$KC_BOOTSTRAP_ADMIN_PASSWORD" $K config credentials $C --server http://localhost:8080 --realm master \
    --user "$KC_BOOTSTRAP_ADMIN_USERNAME"
  client=$($K get clients $C -r main -q clientId=https://dbms.example.com --fields id --format csv --noquotes)
  scope=$($K get client-scopes $C -r main --fields id,name --format csv --noquotes | tr -d "\r" | grep ",groups$" | cut -d, -f1)
  $K update clients/$client/default-client-scopes/$scope $C -r main
  rm -f /tmp/kcadm.config'
```

#### WebProtégé client

WebProtégé signs users in through the client `https://<WEBPROTEGE_WEBPROTEGE_DOMAIN>` (`/webprotege/oidc/login`). The realm template creates it, an import into an existing realm does not. Without it, WebProtégé logs `OIDC SSO is disabled` and shows its own login page. For realms imported earlier, create it once; a second run changes nothing and prints the secret again:

```bash
docker exec keycloak--keycloak--app bash -c '
  K=/opt/keycloak/bin/kcadm.sh; C="--config /tmp/kcadm.config"; R=main; D=webprotege.example.com
  KC_CLI_PASSWORD="$KC_BOOTSTRAP_ADMIN_PASSWORD" $K config credentials $C --server http://localhost:8080 --realm master \
    --user "$KC_BOOTSTRAP_ADMIN_USERNAME"
  client=$($K get clients $C -r $R -q clientId=https://$D --fields id --format csv --noquotes)
  if [ -z "$client" ]; then
    $K create clients $C -r $R -s clientId=https://$D -s "name=WebProtégé SSO" \
      -s rootUrl=https://$D/ -s baseUrl=https://$D/ \
      -s "redirectUris=[\"https://$D/webprotege/oidc/callback\"]" -s "webOrigins=[\"+\"]" \
      -s publicClient=false -s standardFlowEnabled=true -s directAccessGrantsEnabled=false \
      -s "attributes.\"post.logout.redirect.uris\"=https://$D/*"
    client=$($K get clients $C -r $R -q clientId=https://$D --fields id --format csv --noquotes)
  fi
  scope=$($K get client-scopes $C -r $R --fields id,name --format csv --noquotes | tr -d "\r" | grep ",groups$" | cut -d, -f1)
  [ -n "$scope" ] && $K update clients/$client/default-client-scopes/$scope $C -r $R
  $K get clients/$client/client-secret $C -r $R --fields value --format csv --noquotes
  rm -f /tmp/kcadm.config'
```

Replace `main` with your `KC_REALM` and `webprotege.example.com` with `WEBPROTEGE_WEBPROTEGE_DOMAIN`. Then hand the printed secret to WebProtégé, which also writes it into `.env`:

```bash
01_scripts/webprotege/configure-oidc.bash --client-id https://webprotege.example.com --client-secret <secret> \
  --issuer-uri https://auth.example.com/realms/main
```

---

## 2. Nextcloud Configuration

### 2.1 Required Apps

| App | Purpose |
|-----|---------|
| **user_oidc** | Drive web login (**Anmelden mit SCS SSO Login**) + Bearer token validation for API requests |
| **sociallogin** | Installed by post-install hook only to supply Keycloak client settings; **disabled** after `40-configure-user-oidc-bearer.sh` to avoid a second login button |
| **ID4me** (in `user_oidc`) | Optional domain-based OIDC discovery — **disabled**; SCS uses a fixed Keycloak provider only |

Install and configure (post-install hooks: `30-install-sociallogin.sh`, `31-install-user-oidc.sh`, then `40-configure-user-oidc-bearer.sh`):

```bash
docker exec nextcloud--nextcloud php /var/www/html/occ app:install sociallogin
docker exec nextcloud--nextcloud php /var/www/html/occ app:enable sociallogin
docker exec nextcloud--nextcloud php /var/www/html/occ app:install user_oidc
docker exec nextcloud--nextcloud php /var/www/html/occ app:enable user_oidc
docker exec nextcloud--nextcloud bash /docker-entrypoint-hooks.d/post-installation/40-configure-user-oidc-bearer.sh
```

The bearer hook reads Keycloak client settings from sociallogin, registers a single `user_oidc` provider named **SCS SSO Login**, disables ID4me, enforces SSO-only login (`hide_login_form`, `allow_multiple_user_backends=0`), then disables sociallogin.

### 2.2 SSO-only login (no default password form)

Drive web login is restricted to Keycloak SSO. The post-install hook `40-configure-user-oidc-bearer.sh` sets:

| Setting | Value | Effect |
|---------|-------|--------|
| `hide_login_form` (system) | `true` | Hides username/password on `/login`; SSO button remains |
| `allow_multiple_user_backends` (`user_oidc`) | `0` | With one provider, `/login` redirects straight to Keycloak |
| `lost_password_link` (system) | `disabled` | No “forgot password” link (passwords are not used for web login) |

**Admin emergency login** (local password still configured): `https://drive.example.com/login?direct=1`

Manual apply on an existing instance:

```bash
docker exec nextcloud--nextcloud php /var/www/html/occ config:system:set hide_login_form --type=boolean --value=true
docker exec nextcloud--nextcloud php /var/www/html/occ config:system:set lost_password_link --value=disabled
docker exec nextcloud--nextcloud php /var/www/html/occ config:app:set user_oidc allow_multiple_user_backends --value=0
```

**Note:** `NEXTCLOUD_SOCIALLOGIN_HIDE_DEFAULT_LOGIN` in `.env` only affects the **sociallogin** app. Because sociallogin is disabled after setup, use **`hide_login_form`** (Nextcloud core) instead.

### 2.3 Drive Web Login (user_oidc)

One provider handles both browser login and Bearer validation:

- **Identifier**: `SCS SSO Login` (button label: *Anmelden mit SCS SSO Login*)
- **Client ID**: Same as Nextcloud client in Keycloak (e.g. `https://drive.example.com`)
- **Client Secret**: Must match Keycloak
- **Discovery**: `https://auth.example.com/realms/your-realm/.well-known/openid-configuration`

### 2.4 user_oidc Provider (Web + Bearer)

```bash
docker exec nextcloud--nextcloud php /var/www/html/occ user_oidc:provider "SCS SSO Login" \
  --clientid "https://drive.example.com" \
  --clientsecret "YOUR_NEXTCLOUD_CLIENT_SECRET" \
  --discoveryuri "https://auth.example.com/realms/your-realm/.well-known/openid-configuration" \
  --postlogouturi "https://drive.example.com/" \
  --send-id-token-hint=1 \
  --check-bearer=1 \
  --bearer-provisioning=1 \
  --mapping-display-name=preferred_username \
  --mapping-avatar=picture \
  --unique-uid=0 \
  --no-warnings -n
docker exec nextcloud--nextcloud php /var/www/html/occ app:disable sociallogin -n
```

Important flags:

- `--check-bearer=1`: Validate Bearer tokens on API requests
- `--bearer-provisioning=1`: Auto-provision users when Bearer token is valid
- `--postlogouturi`: Where Keycloak redirects after federated logout (Drive home URL)
- `--send-id-token-hint=1`: Pass the stored ID token to Keycloak's `end_session_endpoint` (recommended for RP-initiated logout)
- `--mapping-avatar=picture`: Take the Drive profile picture from the Keycloak claim `picture` (an image URL the Nextcloud container can reach; PNG or JPEG, exactly square, otherwise Nextcloud logs `Image is not square` and keeps the placeholder). Users without the attribute keep the generated placeholder.

**Do not** add a second provider with identifier `Keycloak` — that creates a duplicate login button.

### 2.5 config.php Settings

Add to Nextcloud `config/config.php`:

```php
$config['user_oidc'] = [
  // Enable Bearer token validation for API requests
  'oidc_provider_bearer_validation' => true,

  // Disable azp check: tokens from SCS Manager have azp = SCS Manager client,
  // not Nextcloud. Audience check is sufficient for security.
  'bearer_validation_azp_check' => false,
];
```

| Setting | Value | Purpose |
|---------|-------|---------|
| `oidc_provider_bearer_validation` | `true` | Enable Bearer token validation |
| `bearer_validation_azp_check` | `false` | Allow tokens where `azp` is SCS Manager (cross-client) |

### 2.6 SCS Manager `oidcUsernamePrefix`

In **SCS Manager → Settings → Nextcloud**, **OIDC username prefix** must match the Drive account id that `user_oidc` provisions:

| Value | Drive account id |
|-------|------------------|
| `{empty}` | Raw Keycloak `sub` (current `user_oidc` with `--unique-uid=0`) |
| `keycloak-` | Legacy `keycloak-{sub}` (old **sociallogin** installs) |

The module stores `{empty}` in config and resolves it to no prefix at runtime — a bare empty string in `drush config:set` is rejected as “not set”.

```bash
docker compose exec -T scs-manager--drupal drush config:set soda_scs_manager.settings nextcloud.generalSettings.oidcUsernamePrefix '{empty}' -y
```

Bearer connect and manual Login Flow v2 both persist the `cloud/user` id to Keycloak; JupyterHub reads those attributes at spawn time.

---

**Why disable `bearer_validation_azp_check`?**

The `azp` (authorized party) claim identifies who requested the token — always the SCS Manager client. Nextcloud would reject these tokens if it required `azp` to match its own client ID. The `aud` (audience) check, enforced via the Keycloak audience mapper, already ensures the token is intended for Nextcloud.

---

## 3. Verification

### 3.1 Web Login

1. Log out of Nextcloud.
2. Open `https://drive.example.com/login` — you should be redirected to Keycloak (or see only the SSO button if redirect is skipped).
3. After Keycloak auth, you land back on Drive without using a local password.

### 3.2 Bearer Token Verification

While logged in via Keycloak, go to **Connected Accounts** (`/user/{id}/connected-accounts`). The Nextcloud section shows the connection status:

- **Connected via SSO** — Bearer token (audience) is accepted by Nextcloud.
- **Connected via app password** — Login Flow v2 credentials are stored (fallback when Bearer is not configured).

### 3.3 Logout (Single Logout Service)

When logging out of Drive while signed in via SSO, Nextcloud redirects through **`/apps/user_oidc/sls`** (Single Logout Service). That is expected: the app ends the local session and forwards the browser to Keycloak's `end_session_endpoint`, then back to the Drive home page.

Quick check (unauthenticated request should redirect, not 404):

```bash
curl -sI 'https://drive.example.com/apps/user_oidc/sls' | grep -E '^(HTTP|location:)'
# HTTP/2 303
# location: https://auth.example.com/realms/.../protocol/openid-connect/logout?post_logout_redirect_uri=...
```

The other direction: a logout in the SCS Manager (or any other app) ends the Keycloak session, and Keycloak then calls Drive's **backchannel logout** URL, so the Drive session ends too. Without it, the next person on a shared computer sees the previous user's files in Drive. The realm template sets the URL on the Nextcloud client and turns **Front channel logout** off there: while it is on, Keycloak never calls the backchannel URL. The last path segment is the `user_oidc` provider ID (`SCS SSO Login`, URL-encoded). Realms imported earlier need both once:

```bash
docker exec keycloak--keycloak--app bash -c '
  K=/opt/keycloak/bin/kcadm.sh; C="--config /tmp/kcadm.config"
  KC_CLI_PASSWORD="$KC_BOOTSTRAP_ADMIN_PASSWORD" $K config credentials $C --server http://localhost:8080 --realm master \
    --user "$KC_BOOTSTRAP_ADMIN_USERNAME"
  id=$($K get clients $C -r main -q clientId=https://drive.example.com --fields id --format csv --noquotes)
  $K update clients/$id $C -r main -s frontchannelLogout=false \
    -s "attributes.\"backchannel.logout.url\"=https://drive.example.com/apps/user_oidc/backchannel-logout/SCS%20SSO%20Login"
  rm -f /tmp/kcadm.config'
```

Replace `main` and `drive.example.com` with your realm and Drive domain. Keycloak must reach the Drive domain over HTTPS with a certificate it trusts.

### 3.4 Checklist

- [ ] Keycloak: audience mapper on profile scope **and** SCS Manager client (tokens must include Drive client ID in `aud`)
- [ ] SCS Manager Drupal OIDC client requests `profile` scope
- [ ] Nextcloud: `user_oidc` enabled, provider **SCS SSO Login** with `--check-bearer=1`, `--postlogouturi`, `--send-id-token-hint=1`
- [ ] Nextcloud: `sociallogin` disabled (no duplicate login button)
- [ ] Nextcloud: SSO-only login (`hide_login_form`, `allow_multiple_user_backends=0`, `lost_password_link=disabled`)
- [ ] Nextcloud: `user_oidc` ID4me disabled (`id4me_enabled=0`)
- [ ] config.php: `oidc_provider_bearer_validation` = true, `bearer_validation_azp_check` = false
- [ ] User logged out and back in to SCS Manager after audience mapper changes (fresh access token)

---

## 4. Troubleshooting

### 401 "Current user is not logged in" from Nextcloud

**Cause**: Nextcloud rejects the Bearer token.

**Checks**:

1. **Audience**: Token `aud` must include the Nextcloud client ID. Add the audience mapper and ensure SCS Manager requests the `profile` scope.
2. **azp check**: Disable `bearer_validation_azp_check` in config.php (see §2.5).
3. **Stale token**: Log out and log back in to SCS Manager to get a new access token with the correct `aud` (ID tokens are not used for Bearer checks).
4. **user_oidc provider**: Verify `check_bearer=1` via `occ user_oidc:providers`.

### Bearer OK but automatic connect still fails (getapppassword 404)

**Cause**: On SSO-only Drive accounts, `GET /ocs/v2.php/core/getapppassword` does not work with a Bearer token (nginx 404 / no session password). SCS Manager falls back to `occ user:add-app-password` inside the `nextcloud--nextcloud` container.

**Checks**:

1. Portainer/docker-exec from SCS Manager must reach `nextcloud--nextcloud`.
2. Drupal log: `Nextcloud SSO occ app password failed` — inspect occ output.
3. Legacy sociallogin users may have Drive id = `keycloak-{sub}`; current `user_oidc` users use the raw Keycloak `sub`. Stored credentials and `oidcUsernamePrefix` in SCS Manager must match the account id used for WebDAV/Basic auth.

### Two SSO buttons on the Drive login page

**Cause**: **sociallogin** and **user_oidc** were both active, **ID4me** was enabled in `user_oidc`, or a legacy provider identifier `Keycloak` exists alongside *SCS SSO Login*.

**Fix**: Keep a single `user_oidc` provider named `SCS SSO Login`, delete any legacy `Keycloak` provider, disable ID4me and sociallogin:

```bash
docker exec nextcloud--nextcloud php /var/www/html/occ config:app:set user_oidc id4me_enabled --value=0
docker exec nextcloud--nextcloud php /var/www/html/occ user_oidc:provider:delete Keycloak --force -n
docker exec nextcloud--nextcloud php /var/www/html/occ app:disable sociallogin -n
```

Or re-run `40-configure-user-oidc-bearer.sh`.

### 404 on `/apps/user_oidc/sls` during logout

**Expected flow**: Logout → `/apps/user_oidc/sls` → Keycloak logout → `post_logout_redirect_uri` (Drive home).

**Cause (common)**:

1. **Missing post-logout URI** on the `user_oidc` provider — Keycloak may redirect to an invalid or disallowed URL.
2. **Stale provider in session** after deleting/renaming a provider (e.g. legacy `Keycloak`) — `user_oidc` returns 404 *There is no such OpenID Connect provider*.
3. **Bare nginx 404** (not the Nextcloud error page) — request did not reach PHP; check the Nextcloud reverse-proxy container and Traefik routing.

**Fix**:

```bash
docker exec nextcloud--nextcloud php /var/www/html/occ user_oidc:provider "SCS SSO Login" \
  --clientid "https://drive.example.com" \
  --clientsecret "YOUR_NEXTCLOUD_CLIENT_SECRET" \
  --discoveryuri "https://auth.example.com/realms/your-realm/.well-known/openid-configuration" \
  --postlogouturi "https://drive.example.com/" \
  --send-id-token-hint=1 \
  --check-bearer=1 --bearer-provisioning=1 \
  --mapping-display-name=preferred_username --mapping-avatar=picture --unique-uid=0 -n
```

Keycloak Drive client: `post.logout.redirect.uris` must include `https://drive.example.com/*` (wildcard is fine in the realm template).

After fixing, log in to Drive again (fresh SSO session) before testing logout.

### „Zu viele Anfragen“ / HTTP 429 beim Logout

**Symptom**: Beim Abmelden erscheint *Zu viele Anfragen aus deinem Netzwerk* (Nextcloud-Seite `core/templates/429.php`), oft auf `/apps/user_oidc/sls`.

**Cause**: Nextcloud **Brute-Force-Schutz** (nicht Traefik). `user_oidc` markiert fehlgeschlagene OIDC-Login-/Logout-Antworten als „throttled“ (`userOidcLogin`, `userOidcCode`, `userOidcSingleLogout`). Nach dem Standard-Limit (10 Versuche pro Subnetz / 12 h, vollständige Sperre nach 10 in 30 min) blockiert Nextcloud weitere Anfragen von derselben IP/Subnetz — z. B. nach wiederholten Logout-Tests oder SSO-Fehlkonfiguration.

**Sofort-Hilfe** (IP des betroffenen Clients ersetzen — aus Browser, Reverse-Proxy-Log oder `X-Forwarded-For`):

```bash
docker exec nextcloud--nextcloud php /var/www/html/occ security:bruteforce:attempts <CLIENT_IP> userOidcSingleLogout
docker exec nextcloud--nextcloud php /var/www/html/occ security:bruteforce:reset <CLIENT_IP>
```

Danach Logout erneut testen. Alternativ **30 Minuten warten** (Sperre läuft ab).

**Prävention** (bereits im Post-Install-Hook):

- `auth.bruteforce.max-attempts` = `25` in `10-configure-nextcloud.sh` (etwas höher für NAT/Uni-Netze)
- Provider korrekt konfigurieren (`postlogouturi`, kein Legacy-Provider) — erfolgreicher Logout zählt **nicht** als Fehlversuch

### Token claims for debugging

Decode your access token (base64url-decode the middle part). You should see:

```json
{
  "iss": "https://auth.example.com/realms/your-realm",
  "aud": ["https://manager.example.com", "https://drive.example.com"],
  "azp": "https://manager.example.com",
  "sub": "..."
}
```

`aud` must contain the Nextcloud client ID. `azp` will be the SCS Manager client — that is expected when `bearer_validation_azp_check` is disabled.

### Social Login not showing Keycloak button

- Verify Social Login custom_providers includes the Keycloak provider with correct client ID, secret, and URLs.
- Check Nextcloud logs: `docker exec nextcloud--nextcloud tail -f /var/www/html/data/nextcloud.log`

### user_oidc provider not found

Re-run the `user_oidc:provider` command. Ensure the client secret matches Keycloak exactly (no extra spaces or encoding issues).

### Login Flow v2 returns 403 / `user=` empty (Connect popup)

**Cause**: Login Flow v2’s grant page does not work on SSO-only Drive (`hide_login_form` / no password form). New users cannot authenticate inside the SCS Manager popup.

**Recommended fix**: Enable **Use OIDC Bearer token for Nextcloud** in SCS Manager settings and ensure `user_oidc` Bearer validation is configured (see §2.3). The first-login wizard then verifies Drive via the existing Keycloak session — no popup.

**Legacy workaround**: Log into Drive once at `/login` via **Log in with SCS SSO Login**, then retry Connect.

### App password creation fails / "app client account is not created"

**Cause**: The Nextcloud `user_oidc` account does not exist yet and bearer-provisioning is disabled or the Bearer token is rejected (missing `aud` audience).

**Solution**:

- With **Bearer mode** and `--bearer-provisioning=1`: the first successful status check or API call from SCS Manager auto-provisions the Drive user with the Keycloak `sub` (raw UUID when `oidcUsernamePrefix` is empty) — no separate Drive web login required.
- Otherwise: log into Drive via Social Login once, then retry.

**Verify bearer-provisioning**:

```bash
docker exec nextcloud--nextcloud php /var/www/html/occ config:list --private | grep -i bearer
```

---

## 5. Environment Variables (SCS Deployment)

Relevant variables for the SCS deployment:

| Variable | Description |
|----------|-------------|
| `NEXTCLOUD_NEXTCLOUD_DOMAIN` | Nextcloud URL, used as client ID (e.g. `drive.example.com`) |
| `NEXTCLOUD_CLIENT_SECRET` | Nextcloud Keycloak client secret |
| `SCS_MANAGER_DOMAIN` | SCS Manager URL, used as client ID |
| `KC_DOMAIN` | Keycloak base URL (e.g. `https://auth.example.com`) |
| `KC_REALM` | Keycloak realm name |

Post-install hooks (`40-configure-user-oidc-bearer.sh`, `30-install-sociallogin.sh`) use these to configure Nextcloud automatically.

---

## Related documentation

- [SCS Manager user create and delete routines](../service-infrastructure/scs-manager-user-lifecycle.md) — Keycloak user provisioning, Nextcloud credential attributes in Keycloak, validation, and cleanup when a Drupal user is deleted.
