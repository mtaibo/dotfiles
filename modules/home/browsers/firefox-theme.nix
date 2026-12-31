# Firefox's look, shared by every host with Stylix (NixOS via
# modules/nixos/gui/stylix.nix, macOS via modules/home/browsers/firefox-darwin.nix).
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
    # opacity and everything on top is see-through, so the toolbar and blank
    # tabs show the blurred desktop (websites don't, except Telegram, see
    # assets/firefox/glass-tabs.js). Hyprland needs an opacity rule for it (see
    # modules/home/desktop/hyprland.nix) and macOS a script that turns the blur
    # on (assets/firefox/macos-blur.js).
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
      /* No search engine switcher at the start of the address bar. It was what
         kept typed text off the edge, so the text gets that room back. */
      #urlbar-searchmode-switcher, #urlbar .searchmode-switcher { display: none !important; }
      #urlbar[pageproxystate="invalid"] #urlbar-input { padding-inline-start: 8px !important; }
      /* No translate button in the address bar. */
      #translations-button { display: none !important; }
      /* With a single tab the theme hides the tab, but the tab strip below the
         toolbar keeps its height and leaves an empty band above the page. */
      @media -moz-pref("gnomeTheme.hideSingleTab") {
        :root:not([customizing]) #TabsToolbar:not(:has(tab:not([hidden]) ~ tab:not([hidden]))):not(:has(tab[pinned]:not([hidden]))):not(:has(tab-group)) {
          visibility: collapse !important;
        }
      }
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
      /* Nor the hint it shows while there are no favourites. */
      #personal-toolbar-empty { display: none !important; }
      /* No minimise/maximise/close buttons: Hyprland tiles windows, and kitty hides them on the Mac too.
         display, not visibility: a collapsed box still counts 16px when Firefox
         checks whether the toolbar fits, so home and the favourites star would
         sit in the overflow menu for good. */
      .titlebar-buttonbox-container { display: none !important; }
    '';
    userContent = lib.mkAfter ''
      @-moz-document url("about:blank"), url("about:newtab"), url("about:home") {
        :root, body { background: transparent !important; }
      }
      /* The new tab page still draws its customise (pencil) button: hide all of it. */
      @-moz-document url("about:newtab"), url("about:home") {
        body > * { display: none !important; }
      }
      /* Telegram on the glass: no wallpaper (the first thing in #Main; its class
         names change with every release) and a lighter chat list. Bubbles,
         header and menus keep their own surface so text stays readable. */
      @-moz-document url-prefix("https://web.telegram.org/a/") {
        html, body { background: transparent !important; }
        /* Hidden, not removed: Telegram still measures it to draw on it. */
        #Main > div:first-child:has(> div[aria-hidden="true"]:last-child) { visibility: hidden !important; }
        /* Narrower than this the list slides over the chat and has to cover it. */
        @media (width >= 926px) {
          #LeftColumn { --left-column-glass-tint: 25% !important; }
        }
      }
    '';
  };
}
