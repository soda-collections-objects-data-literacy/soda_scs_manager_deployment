#!/usr/bin/env bash
# Sets the SCS defaults of openid_connect.settings on the SCS Manager site:
# SSO button above the login form, SSO users may register, Keycloak session
# ends with the Drupal logout, and members of KC_ADMIN_GROUPS receive the
# Drupal role administrator. Mappings of other roles (e.g. scs_user) are kept.
#
# Without it the module defaults stay active: no SSO button, and the first SSO
# login of an approved user fails with "Only administrators can register new
# accounts". The values are stored as normal configuration, so they stay
# editable at /admin/config/people/openid-connect/settings.
#
# With force_reset_role_mappings an SSO login also takes the role
# administrator away from accounts that are not in KC_ADMIN_GROUPS, including
# admins who got the role by hand. On an existing site run --check first: it
# shows what would change and lists the current administrators, and saves
# nothing.
#
# Run once after the first start of the manager (post-configuration checklist):
#   bash 01_scripts/scs-manager-stack/apply-openid-settings.bash [--check]

set -euo pipefail

check_only=0
case "${1:-}" in
  "") ;;
  --check) check_only=1 ;;
  *) echo "Usage: $0 [--check]" >&2; exit 2 ;;
esac

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../global/scs-container-names.bash"

if [[ -z "${KC_ADMIN_GROUPS:-}" ]]; then
  echo "Error: KC_ADMIN_GROUPS is empty. Set it in .env before applying OpenID settings." >&2
  exit 1
fi

# redirect_logout must be an internal path: openid_connect builds it with
# internal:/, an absolute URL throws on every logout.
# The group name is passed in the environment, not interpolated into PHP.
docker exec -e SCS_ADMIN_GROUP="${KC_ADMIN_GROUPS}" -e SCS_CHECK_ONLY="${check_only}" "${SCS_CONTAINER_MANAGER}" drush php:eval '
  $group = getenv("SCS_ADMIN_GROUP");
  if (!is_string($group) || $group === "") {
    throw new \RuntimeException("SCS_ADMIN_GROUP is empty.");
  }
  $checkOnly = getenv("SCS_CHECK_ONLY") === "1";
  $config = \Drupal::configFactory()->getEditable("openid_connect.settings");
  // Only the administrator mapping is ours; mappings set by hand for other
  // roles stay.
  $roleMappings = $config->get("role_mappings") ?? [];
  $roleMappings["administrator"] = [$group];
  $values = [
    "user_login_display" => "above",
    "always_save_userinfo" => TRUE,
    "connect_existing_users" => FALSE,
    "override_registration_settings" => TRUE,
    "end_session_enabled" => TRUE,
    "redirect_login" => "/soda-scs-manager",
    "redirect_logout" => "/user/login",
    "force_reset_role_mappings" => TRUE,
    "role_mappings" => $roleMappings,
  ];
  $changed = 0;
  foreach ($values as $key => $value) {
    $current = $config->get($key);
    if ($current !== $value) {
      echo "  " . $key . ": " . json_encode($current) . " -> " . json_encode($value) . "\n";
      $changed++;
    }
    $config->set($key, $value);
  }
  $admins = \Drupal::entityTypeManager()->getStorage("user")->loadByProperties(["roles" => "administrator"]);
  $names = array_map(static fn ($account): string => $account->getAccountName(), $admins);
  echo "Drupal administrators now: " . ($names === [] ? "none" : implode(", ", $names)) . "\n";
  echo "At their next SSO login, those not in the Keycloak group " . $group . " lose the role.\n";
  if ($checkOnly) {
    echo $changed . " setting(s) would change; nothing saved (--check).\n";
    return;
  }
  $config->save();
  echo "openid_connect.settings saved; " . $changed . " setting(s) changed.\n";
'
