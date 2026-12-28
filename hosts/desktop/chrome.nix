# Chrome for the AI agents (Claude's /chrome, Antigravity's /browser), which don't
# drive Firefox. `desktop chrome` opens it from an SSH session (desktop-control,
# remote-play.nix). Chrome has no userChrome.css: it gets as close to Firefox's
# look (modules/home/browsers/firefox-theme.nix) as policies and Hyprland allow.
{ pkgs, ... }:
let
  palette = import ../../modules/common/palette.nix;
in {
  programs.chromium = {
    enable = true; # only writes the policies, also for Google Chrome
    extraOpts = {
      BrowserThemeColor = "#${palette.base00}";
      BrowserColorScheme = 2; # dark
      NewTabPageLocation = "about:blank";
      HomepageLocation = "about:blank";
      HomepageIsNewTabPage = false;
      ShowHomeButton = true;
      BookmarkBarEnabled = false;

      # None of its own offers and notices.
      DefaultBrowserSettingEnabled = false;
      PromotionsEnabled = false;
      MetricsReportingEnabled = false;
      BackgroundModeEnabled = false;
      PasswordManagerEnabled = false;
      GenAiDefaultSettings = 2;
      LensOverlaySettings = 1;

      ExtensionSettings.fcoeoabgfenejglbffodgkkbkcdhcgfn = { # Claude in Chrome
        installation_mode = "normal_installed";
        update_url = "https://clients2.google.com/service/update2/crx";
        toolbar_pin = "force_pinned";
      };
    };
  };

  home-manager.users.migueltaibo = {
    home.packages = [
      (pkgs.google-chrome.override {
        commandLineArgs = [
          "--ozone-platform=wayland"
          "--force-device-scale-factor=1.2" # Firefox's scale
          "--password-store=basic" # there's no keyring here
          "--no-first-run"
        ];
      })
    ];
    # Glass over the whole window: unlike Firefox, Chrome can't leave websites out.
    wayland.windowManager.hyprland.settings.windowrule = [ "opacity 0.94 override, class:^(google-chrome)$" ];
  };
}
