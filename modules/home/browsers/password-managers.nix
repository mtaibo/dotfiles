# 1Password in Firefox, only on Miguel's account.
{ lib, pkgs, ... }:
{
  programs.firefox.policies.ExtensionSettings = {
    "{d634138d-c276-4fc8-924b-40a0ea21d284}" = {
      install_url = "https://addons.mozilla.org/firefox/downloads/latest/1password-x-password-manager/latest.xpi";
      installation_mode = "normal_installed";
      default_area = "navbar";
      private_browsing = true;
    };
    # Bitwarden, out of the profiles that had it: two managers fight over the same
    # fields and passkeys. This can go once every computer has updated.
    "{446900e4-71c2-419f-a6a7-df9c091e268b}".installation_mode = "blocked";
  } // lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
    # iCloud Passwords (firefox-darwin.nix) can be turned off too.
    "password-manager-firefox-extension@apple.com".installation_mode = lib.mkForce "normal_installed";
  };
}
