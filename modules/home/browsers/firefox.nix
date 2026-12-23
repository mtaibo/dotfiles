{ pkgs, pkgsUnstable, lib, ... }:
with lib;
{
  programs.firefox = {
    enable = true;
    # From unstable: on macOS the page area only turns to glass on newer
    # releases. The Mac installs its own build (modules/darwin/firefox.nix).
    package = mkIf pkgs.stdenv.hostPlatform.isLinux (pkgsUnstable.firefox.override {
      # Through writeText: a bare path loses its store context in the wrapper
      # and the builder sandbox cannot see the flake source.
      extraPrefsFiles = map (f: pkgs.writeText (baseNameOf f) (builtins.readFile f)) [
        ../../../assets/firefox/favorites-button.js
        ../../../assets/firefox/glass-tabs.js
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
      # Nix picks the version (and the theme is tagged per release), so Firefox
      # must not update itself.
      DisableAppUpdate = true;

      ExtensionSettings = {
        "uBlock0@raymondhill.net" = {
          install_url = "https://addons.mozilla.org/firefox/downloads/latest/ublock-origin/latest.xpi";
          installation_mode = "force_installed";
          default_area = "menupanel";
          private_browsing = true;
        };
        # Old theme add-on; blocked so Firefox removes it and Stylix's theme shows.
        "{73a6fe31-595d-460b-a920-fcc0f8843232}".installation_mode = "blocked";
      };
    };

    profiles.default = {
      id = 0;
      isDefault = true;
      name = "default";

      settings = {
        "ui.systemUsesDarkTheme" = 1;
        "browser.aboutConfig.showWarning" = false;
        "media.ffmpeg.vaapi.enabled" = true;
        "extensions.pocket.enabled" = false;
        # The Mac keeps its Retina scale.
        "layout.css.devPixelsPerPx" = mkIf pkgs.stdenv.hostPlatform.isLinux "1.2";
        # The toolbar, set here so it's the same everywhere: home first, and a
        # star right after the address bar that shows the favourites (the
        # bookmarks toolbar), like Safari (assets/firefox/favorites-button.js).
        "browser.uiCustomization.state" = builtins.toJSON {
          placements = {
            nav-bar = [
              "home-button" "back-button" "forward-button" "stop-reload-button"
              "urlbar-container" "favorites-button"
              "downloads-button" "unified-extensions-button"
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
        # Minimal chrome: no Firefox View or extensions buttons, and no tab
        # strip while only one tab is open. Sync stays in the ≡ menu.
        "browser.tabs.firefox-view" = false;
        # The favourites bar starts closed; the star opens it.
        "browser.toolbars.bookmarks.visibility" = "never";
        # Its button is hidden (firefox-theme.nix), so it doesn't offer either.
        "browser.translations.automaticallyPopup" = false;
        "identity.fxaccounts.enabled" = true;
        "gnomeTheme.hideSingleTab" = true;
        "gnomeTheme.hideUnifiedExtensions" = true;
        # Lets the page area show the glass behind; assets/firefox/glass-tabs.js
        # keeps it to blank tabs, so sites without a background stay readable.
        "browser.tabs.allow_transparent_browser" = true;
        "browser.newtabpage.enabled" = false;
        "browser.newtabpage.activity-stream.showSearch" = false;
        "browser.newtabpage.activity-stream.feeds.topsites" = false;
        "browser.newtabpage.activity-stream.feeds.snippets" = false;
        "browser.newtabpage.activity-stream.feeds.section.topstories" = false;
        "browser.newtabpage.activity-stream.feeds.section.highlights" = false;
      };

      # Imported on every start, so this list is all there is: none for now.
      bookmarks = {
        force = true;
        settings = [
          {
            name = "Bookmarks Toolbar";
            toolbar = true;
            bookmarks = [ ];
          }
        ];
      };
    };
  };
}
