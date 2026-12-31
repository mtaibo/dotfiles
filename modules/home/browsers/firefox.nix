{ pkgs, pkgsUnstable, lib, ... }:
with lib;
let
  inherit (pkgs.stdenv.hostPlatform) isLinux;
in {
  programs.firefox = {
    enable = true;
    # From unstable: macOS installs its own Mozilla-signed bundle in
    # firefox-darwin.nix; Linux overrides pkgsUnstable.firefox with autoconfig.
    package = mkIf isLinux (pkgsUnstable.firefox.override {
      extraPrefsFiles = map (f: pkgs.writeText (baseNameOf f) (builtins.readFile f)) [
        ../../../assets/firefox/glass-tabs.js
        ../../../assets/firefox/extension-popups.js
      ];
      extraAutoConfig = ''pref("general.config.sandbox_enabled", false);'';
    });

    policies = {
      DisableTelemetry = true;
      DisableFirefoxStudies = true;
      DisablePocket = true;
      DisableFirefoxScreenshots = true;
      OfferToSaveLogins = false;
      OfferToSaveLoginsDefault = false;
      PasswordManagerEnabled = false;

      ShowHomeButton = true;
      HomepageUrl = "about:blank";
      HomepageStartPage = "none";
      NewTabPage = false;

      OverrideFirstRunPage = "";
      OverridePostUpdatePage = "";
      HardwareAcceleration = true;
      BackgroundMode = false;
      # Nix pins the version alongside firefox-gnome-theme.
      DisableAppUpdate = true;

      ExtensionSettings = {
        "uBlock0@raymondhill.net" = {
          install_url = "https://addons.mozilla.org/firefox/downloads/latest/ublock-origin/latest.xpi";
          installation_mode = "force_installed";
          default_area = "menupanel";
          private_browsing = true;
        };
      };
    };

    profiles.default = {
      id = 0;
      isDefault = true;
      name = "default";

      settings = {
        "ui.systemUsesDarkTheme" = 1;
        "browser.aboutConfig.showWarning" = false;
        "media.ffmpeg.vaapi.enabled" = mkIf isLinux true;
        "extensions.pocket.enabled" = false;
        # The Mac keeps its native Retina scale.
        "layout.css.devPixelsPerPx" = mkIf isLinux "1.2";
        # Identical toolbar across Linux and Mac, with the address bar centred
        # between three buttons on each side.
        "browser.uiCustomization.state" = builtins.toJSON {
          placements = {
            nav-bar = [
              "home-button" "back-button" "forward-button"
              "urlbar-container" "stop-reload-button"
              "downloads-button" "_446900e4-71c2-419f-a6a7-df9c091e268b_-browser-action"
              "unified-extensions-button"
            ];
            TabsToolbar = [ "tabbrowser-tabs" "new-tab-button" "alltabs-button" ];
            PersonalToolbar = [ "personal-bookmarks" ];
            unified-extensions-area = [ "ublock0_raymondhill_net-browser-action" ];
            widget-overflow-fixed-list = [ ];
            vertical-tabs = [ ];
          };
          seen = [ "ublock0_raymondhill_net-browser-action" "developer-button" ];
          dirtyAreaCache = [ "nav-bar" "TabsToolbar" "PersonalToolbar" "unified-extensions-area" ];
          currentVersion = 28;
          newElementCount = 0;
        };
        "browser.tabs.firefox-view" = false;
        "browser.toolbars.bookmarks.visibility" = "never";
        "browser.translations.automaticallyPopup" = false;
        "identity.fxaccounts.enabled" = true;
        "gnomeTheme.hideSingleTab" = true;
        # The extensions (uBlock) open from the main menu instead of a button.
        "extensions.unifiedExtensions.button.always_visible" = false;
        "browser.tabs.allow_transparent_browser" = true;
        "browser.newtabpage.enabled" = false;
        "browser.newtabpage.activity-stream.showSearch" = false;
        "browser.newtabpage.activity-stream.feeds.topsites" = false;
        "browser.newtabpage.activity-stream.feeds.snippets" = false;
        "browser.newtabpage.activity-stream.feeds.section.topstories" = false;
        "browser.newtabpage.activity-stream.feeds.section.highlights" = false;
      };
    };
  };
}
