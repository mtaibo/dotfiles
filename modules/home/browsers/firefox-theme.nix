# Firefox's look, shared by every host with Stylix (the NixOS machines through
# modules/nixos/desktop/stylix.nix, the Mac through modules/darwin/firefox.nix).
{ config, lib, ... }:
let
  c = config.lib.stylix.colors;
  glass = "rgba(${c.base00-rgb-r}, ${c.base00-rgb-g}, ${c.base00-rgb-b}, ${toString config.stylix.opacity.terminal})";
in {
  # Firefox looks like a native GTK app (firefox-gnome-theme) in our colours.
  stylix.targets.firefox = {
    enable = true;
    profileNames = [ "default" ];
    firefoxGnomeTheme.enable = true;
  };

  # mkAfter keeps these below the theme's @import lines.
  programs.firefox.profiles.default = {
    # Glass like kitty: the window itself is the terminal's background at its
    # opacity and everything on top is see-through, so the toolbar and pages
    # without a background (the new tab) show the blurred desktop. Hyprland
    # needs an opacity rule for it (see modules/home/desktop/hyprland.nix).
    userChrome = lib.mkAfter ''
      :root, #main-window {
        appearance: none !important;
        background: ${glass} !important;
        --gnome-headerbar-background: transparent !important;
        --gnome-window-background: transparent !important;
        --tabpanel-background-color: transparent !important;
      }
      /* The window's <body> paints an opaque grey over :root. */
      #main-window > body, #navigator-toolbox, #nav-bar, #TabsToolbar, #titlebar, #PersonalToolbar,
      #browser, #appcontent, #tabbrowser-tabbox, #tabbrowser-tabpanels,
      .browserContainer, .browserStack, browser[type="content"] {
        background: transparent !important;
      }
      .tab-background[selected] { background: rgba(255, 255, 255, 0.08) !important; }
      #firefox-view-button { display: none !important; }
      /* No line between the toolbar and the page: the glass runs on. */
      #navigator-toolbox { border-bottom: 0 !important; }
      /* No search engine switcher at the start of the address bar. */
      #urlbar-searchmode-switcher, #urlbar .searchmode-switcher { display: none !important; }
      /* The address bar's results get a solid surface again: the theme paints
         it on .urlbarView-body-outer, which Firefox 159 no longer has. */
      #urlbar .urlbarView {
        background: var(--gnome-menu-background) !important;
        padding: 6px 8px !important;
      }
      /* The favourites star: outlined, filled while the bar is shown. */
      #favorites-button { list-style-image: var(--gnome-icon-non-starred-symbolic) !important; }
      :root:has(#PersonalToolbar:not([collapsed="true"])) #favorites-button {
        list-style-image: var(--gnome-icon-starred-symbolic) !important;
      }
      /* The favourites bar like Safari's: on the glass, centred. */
      #PersonalToolbar { background: transparent !important; padding-block: 2px 6px !important; }
      #PlacesToolbarItems { justify-content: center !important; }
      #PersonalToolbar #import-button, #PersonalToolbar #OtherBookmarks { display: none !important; }
      /* No minimise/maximise/close buttons: Hyprland tiles windows, and kitty hides them on the Mac too. */
      .titlebar-buttonbox-container { visibility: collapse !important; }
    '';
    userContent = lib.mkAfter ''
      @-moz-document url("about:blank"), url("about:newtab"), url("about:home") {
        :root, body { background: transparent !important; }
      }
      /* The new tab page still draws its customise (pencil) button: hide all of it. */
      @-moz-document url("about:newtab"), url("about:home") {
        body > * { display: none !important; }
      }
    '';
  };
}
