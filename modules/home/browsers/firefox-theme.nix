# Firefox's look, shared by every host with Stylix (NixOS via
# modules/nixos/gui/stylix.nix, macOS via modules/home/browsers/firefox-darwin.nix).
{ config, lib, ... }:
let
  c = config.lib.stylix.colors;
  glassAt = opacity: "rgba(${c.base00-rgb-r}, ${c.base00-rgb-g}, ${c.base00-rgb-b}, ${toString opacity})";
  glass = glassAt config.stylix.opacity.terminal;
  # The palette for Firefox's own pages and for Bitwarden's popup and its menu
  # in websites, each colour also as the "r g b" Bitwarden uses.
  pages = ''
    @-moz-document regexp("moz-extension://[^/]+/(popup/index|overlay/menu-(list|button))\\.html.*"), regexp("about:(preferences|addons|config).*") {
      :root {
    ${lib.concatMapStrings (n: let b = "base0${n}"; in
      "    --p-0${n}: #${c.${b}}; --t-0${n}: ${c."${b}-rgb-r"} ${c."${b}-rgb-g"} ${c."${b}-rgb-b"};\n"
    ) (lib.stringToCharacters "0123456789ABCDEF")}  }
    }
  '' + builtins.readFile ../../../assets/firefox/bitwarden.css
    + builtins.readFile ../../../assets/firefox/settings.css;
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
      .urlbarView {
        background: var(--gnome-menu-background) !important;
        padding: 6px 8px !important;
      }
      /* No star to save the page either: bookmarks live in the main menu. */
      #star-button-box { display: none !important; }
      /* On wide windows the address bar and its buttons stay together in the
         middle; up to 1100px (two windows side by side) they fill the width. */
      #navigator-toolbox #nav-bar { padding-inline: max(6px, (100vw - 1100px) / 2) !important; }
      /* The favourites bar like Safari's: on the glass, centred. */
      #PersonalToolbar { background: transparent !important; padding-block: 2px 6px !important; }
      #PlacesToolbarItems { justify-content: center !important; }
      #PersonalToolbar #import-button, #PersonalToolbar #OtherBookmarks { display: none !important; }
      /* Nor the hint it shows while there are no favourites. */
      #personal-toolbar-empty { display: none !important; }
      /* No minimise/maximise/close buttons: Hyprland tiles windows, and kitty hides them on the Mac too.
         display, not visibility: a collapsed box still counts 16px when Firefox
         checks whether the toolbar fits, so some of its buttons would
         sit in the overflow menu for good. */
      #navigator-toolbox :is(#nav-bar, #TabsToolbar, #toolbar-menubar) .titlebar-buttonbox-container { display: none !important; }
      /* Tabs close with a middle click (three-finger tap on the Mac, see
         assets/macos/middle-click), so no cross on them. */
      #navigator-toolbox #tabbrowser-tabs .tab-close-button { display: none !important; }
      #navigator-toolbox #tabbrowser-tabs[orient="horizontal"] :is(.tab-icon-stack, .tab-label-container) { margin-inline: 0 !important; }
      #navigator-toolbox #tabbrowser-tabs[orient="horizontal"] .tab-icon-stack:not([pinned]) { margin-inline-end: 6px !important; }
      /* Blank tabs get the globe of sites without an icon, not Firefox's logo. */
      .tab-icon-image[src="chrome://branding/content/icon32.png"] {
        content: url("chrome://global/skin/icons/defaultFavicon.svg") !important;
        -moz-context-properties: fill, fill-opacity;
        fill: currentColor;
      }
      /* Bitwarden as one more icon of the set: a key, faded while it's locked and
         in the accent, with no number over it, when it has something for the site. */
      #_446900e4-71c2-419f-a6a7-df9c091e268b_-browser-action .unified-extensions-item-action-button {
        list-style-image: var(--gnome-icon-key-symbolic) !important;
        &[style*="_locked"], &[style*="_gray"] { opacity: 0.45 !important; }
        & .toolbarbutton-badge { display: none !important; }
        &[badge]:not([badge=""]) .toolbarbutton-icon { fill: #${c.base0D} !important; color: #${c.base0D} !important; }
      }
      /* Menu rows without a box of their own until they are pointed at: this
         Firefox gives them the background of its buttons. */
      .subviewbutton { background-color: transparent !important; }
      /* No offer to sign in to sync under the history. */
      sync-promo { display: none !important; }
      /* The site's panel (the shield): one column and plain surfaces. */
      #trustpanel-popup {
        & #trustpanel-graphic-section { background: rgba(255, 255, 255, 0.06) !important; border-color: transparent !important; border-radius: 10px !important; margin: 6px 8px 8px !important; }
        & #trustpanel-graphic-image { inline-size: 32px !important; block-size: 32px !important; }
        & .trustpanel-card-main { align-items: center !important; }
        & #trustpanel-toggle-section, & #trackercount-toggle-section { margin: 0 !important; padding: 6px 12px !important; }
        & :is(#trustpanel-toggle-checkbox-container, #trackercount-toggle-checkbox-container) {
          align-items: center !important;
          & > label { margin: 0 !important; flex: 1 !important; }
          & > moz-toggle { block-size: auto !important; margin: 0 !important; align-self: center !important; }
        }
        & #trustpanel-etp-description { opacity: 0.6; margin-block-start: 4px !important; }
      }
      /* Menus and panels on the same glass as the window. Hyprland blurs what
         is behind (blur:popups in modules/home/desktop/hyprland.nix); on the
         Mac macos-blur.js does, and reads in --window-blur how round they are. */
      :root { --menu-glass: ${glass}; }
      /* Over a blank tab the window's own glass is already dark, and with as
         much again on top nothing would show through. Websites can be white,
         so there it stays dark enough to read. */
      :root:has(#tabbrowser-tabpanels > .deck-selected browser[transparent]) { --menu-glass: ${glassAt "0.4"}; }
      panel:not(.autoscroller, #hack), menupopup:not(.in-menulist, menulist > *, #hack) {
        --window-blur: 16px;
        --panel-background-color: var(--menu-glass) !important;
        --panel-border-color: rgba(255, 255, 255, 0.1) !important;
        --panel-border-radius: 16px !important;
      }
      menupopup:not(.in-menulist, menulist > *, #hack) { --window-blur: 12px; --panel-border-radius: 12px !important; background: transparent !important; }
      panel:has(panelview[id*="446900e4-71c2-419f-a6a7-df9c091e268b"]) .webextension-popup-browser { background: transparent !important; }
      /* The address bar's results are inside the window, so CSS can blur. */
      #urlbar .urlbarView {
        background: var(--menu-glass) !important;
        backdrop-filter: blur(20px);
      }
      /* The main menu, down to what has no button or shortcut at hand. */
      #appMenu-fxa-status2, #appMenu-fxa-sign-in-promo, #appMenu-fxa-separator,
      #appMenu-create-profile-button, #appMenu-profiles-button, #appMenu-menu-message,
      #appMenu-new-tab-button2, #appMenu-new-window-button2, #appMenu-new-ai-window-button,
      #appMenu-new-classic-window-button, #appMenu-tab-groups-button, #appMenu-chats-history-button,
      #appMenu-passwords-button, #appMenu-extensions-themes-button, #appMenu-save-file-button2, #appMenu-more-button2,
      #appMenu-help-button2, #appMenu-referrals-separator, #appMenu-referrals-button,
      #appMenu-quit-button2, #appMenu-mainView toolbarseparator:has(+ #appMenu-quit-button2) {
        display: none !important;
      }
      #appMenu-mainView > .panel-subview-body > toolbarbutton.subviewbutton > .toolbarbutton-icon {
        display: flex !important;
        width: 16px !important;
        height: 16px !important;
        margin-inline-end: 12px !important;
        -moz-context-properties: fill, fill-opacity;
        fill: currentColor;
      }
      #appMenu-new-private-window-button2 { list-style-image: var(--gnome-icon-eye-not-looking-symbolic) !important; }
      #appMenu-history-button { list-style-image: var(--gnome-icon-preferences-system-time-symbolic) !important; }
      #appMenu-bookmarks-button { list-style-image: var(--gnome-icon-non-starred-symbolic) !important; }
      #appMenu-downloads-button { list-style-image: var(--gnome-icon-folder-download-symbolic) !important; }
      #appMenu-unified-extensions-button { list-style-image: var(--gnome-icon-application-x-addon-symbolic) !important; }
      #appMenu-print-button2 { list-style-image: var(--gnome-icon-printer-symbolic) !important; }
      #appMenu-translate-button { list-style-image: var(--gnome-icon-preferences-desktop-locale-symbolic) !important; }
      #appMenu-find-button2 { list-style-image: var(--gnome-icon-edit-find-symbolic) !important; }
      #appMenu-settings-button { list-style-image: var(--gnome-icon-settings-symbolic) !important; }
    '';
    userContent = lib.mkAfter (pages + ''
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
      /* TPCloud draws its own glass once told that the tab is see-through. What
         isn't one of its pages (a file opened in a tab) keeps a solid background. */
      @-moz-document url-prefix("https://cloud.migueltaibo.com/"), url-prefix("https://cloud.migueltaibo.com:8444/") {
        :root { --see-through: 1 !important; }
        :root:not(.see-through) { background-color: Canvas; }
      }
    '');
  };
}
