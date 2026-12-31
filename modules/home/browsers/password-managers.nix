# Bitwarden and 1Password in Firefox, only on Miguel's account. Not forced, so
# the one not in use can be turned off in about:addons: two at once fight over
# the same fields and passkeys.
{ lib, pkgs, ... }:
let
  addon = slug: {
    install_url = "https://addons.mozilla.org/firefox/downloads/latest/${slug}/latest.xpi";
    installation_mode = "normal_installed";
    default_area = "navbar";
    private_browsing = true;
  };
in {
  programs.firefox.policies.ExtensionSettings = {
    "{446900e4-71c2-419f-a6a7-df9c091e268b}" = addon "bitwarden-password-manager";
    "{d634138d-c276-4fc8-924b-40a0ea21d284}" = addon "1password-x-password-manager";
  } // lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
    # iCloud Passwords (firefox-darwin.nix) can be turned off too.
    "password-manager-firefox-extension@apple.com".installation_mode = lib.mkForce "normal_installed";
  };
}
