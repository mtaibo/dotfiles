# Mail, only on Miguel's account. The accounts are added by hand in Thunderbird:
# this repo is public.
{ config, lib, pkgs, pkgsUnstable, ... }:
let
  inherit (pkgs.stdenv.hostPlatform) isDarwin;
  c = config.lib.stylix.colors;
  bases = lib.genAttrs (map (n: "0${n}") (lib.stringToCharacters "0123456789ABCDEF")) (n: "#${c."base${n}"}");
  # The same glass as Firefox's.
  window = "rgba(${c.base00-rgb-r}, ${c.base00-rgb-g}, ${c.base00-rgb-b}, ${toString config.stylix.opacity.terminal})";
  # On macOS the app has to ask for the blur itself, with kitty's radius.
  macosBlur = pkgs.replaceVars ../../assets/firefox/macos-blur.js {
    blurRadius = toString config.programs.kitty.settings.background_blur;
  };
  thunderbird = pkgsUnstable.thunderbird.override {
    extraPrefsFiles = [ (pkgs.writeText "interface.js" (builtins.readFile ../../assets/thunderbird/interface.js)) ]
      ++ lib.optional isDarwin macosBlur;
    extraAutoConfig = ''pref("general.config.sandbox_enabled", false);'';
  };
  palette = ''
    :root {
    ${lib.concatStrings (lib.mapAttrsToList (n: v: "  --p-${n}: ${v};\n") bases)}  --p-window: ${window};
    }
  '';

  # Lucide's icons in place of Thunderbird's. They go inside the CSS, where
  # Firefox's engine lets them take the colour of what is around them.
  lucide = builtins.fetchTarball {
    url = "https://registry.npmjs.org/lucide-static/-/lucide-static-1.98.0.tgz";
    sha256 = "1kr21zwh2ihkyfwv81rir2ars4h895878rkmwaam2dr7h2fiqq9d";
  };
  svg = name: lib.replaceStrings
    [ "\"" "\n" "currentColor" "stroke-width='2'" "<" ">" "#" ]
    [ "'" " " "context-stroke" "stroke-width='1.75'" "%3C" "%3E" "%23" ]
    (builtins.readFile "${lucide}/icons/${name}.svg");
  icons = lib.mapAttrs (_: svg) {
    inbox = "inbox"; draft = "file-pen-line"; sent = "send"; archive = "archive"; spam = "shield-alert";
    trash = "trash-2"; folder = "folder"; folder-filter = "folder-search"; outbox = "upload"; template = "files";
    mail = "mail"; mail-secure = "mail"; new-mail = "square-pen"; pencil = "square-pen"; unread = "mail-open";
    reply = "reply"; reply-all = "reply-all"; reply-list = "reply-all"; forward = "forward"; restore = "archive-restore";
    star-sm = "star"; attachment = "paperclip"; attachment-sm = "paperclip"; trash-sm = "trash-2";
    kebab = "ellipsis"; more = "ellipsis"; app-menu = "menu"; search = "search"; filter = "list-filter";
    display-options = "arrow-up-down"; tag = "tag"; address-book = "book-user"; contact = "user-round"; user = "user-round";
    add = "plus"; eye = "eye"; font = "a-large-small"; settings = "settings"; account-settings = "circle-user-round";
    extension = "puzzle"; tools = "wrench"; download = "download"; file = "file"; photo-ban = "image-off";
    close = "x"; check = "check"; lock = "lock"; lock-disabled = "lock-open"; spelling = "spell-check"; print = "printer";
    calendar = "calendar"; tasks = "list-checks"; sync = "refresh-cw"; link = "link"; quote = "quote";
  } // {
    # The star is the one that gets filled in.
    star = lib.replaceStrings [ "fill='none'" ] [ "fill='context-fill'" ] (svg "star");
  };
  # The compose window refuses images inside the CSS: it keeps Thunderbird's.
  iconVars = ''
    :root:not(#msgcomposeWindow) {
    ${lib.concatStrings (lib.mapAttrsToList (n: v: "  --icon-${n}: url(\"data:image/svg+xml,${v}\") !important;\n") icons)}}
  '';
in {
  programs.thunderbird = {
    enable = true;
    # On macOS nixpkgs leaves autoconfig.js where only Firefox looks for it.
    package = if !isDarwin then thunderbird else thunderbird.overrideAttrs (old: {
      buildCommand = old.buildCommand + ''
        resources="$out/Applications/Thunderbird.app/Contents/Resources"
        mkdir -p "$resources/defaults/pref"
        cp "$resources/browser/defaults/preferences/autoconfig.js" "$resources/defaults/pref/"
      '';
    });
    profiles.default = {
      isDefault = true;
      settings = {
        "datareporting.healthreport.uploadEnabled" = false;
        "mailnews.start_page.enabled" = false;
        "toolkit.legacyUserProfileCustomizations.stylesheets" = true;
        # For the icons above to take their colour.
        "svg.context-properties.content.enabled" = true;
        # Folders, list and message side by side; two roomy lines per message.
        "mail.pane_config.dynamic" = 2;
        "mail.threadpane.listview" = 0;
        "mail.threadpane.cardsview.rowcount" = 2;
        "mail.uidensity" = 2;
        "mail.uifontsize" = if isDarwin then 14 else 16;
        # People by their name, weekdays for this week's mail.
        "mail.addressDisplayFormat" = 2;
        # The list keeps the names it has written until this number changes.
        "mail.displayname.version" = 2;
        "mail.ui.display.dateformat.thisweek" = 4;
        # Messages without a font of their own, in the interface's.
        "mail.fixed_width_messages" = false;
        "font.default.x-western" = "sans-serif";
        # Images load without asking, at the cost of telling senders the message was
        # opened. Scripts never run in messages either way.
        "mailnews.message_display.disable_remote_image" = false;
        # Every folder on the server: Microsoft doesn't mark the ones made in
        # Outlook as subscribed, and Thunderbird hides those by default.
        "mail.server.default.using_subscription" = false;
        # Dates the way the system writes them, not in English.
        "intl.regional_prefs.use_os_locales" = true;
        # The tab strip only shows up with a second tab.
        "mail.tabs.autoHide" = true;
        # No "know your rights" or donation notices.
        "mail.rights.version" = 1;
        "mail.inappnotifications.enabled" = false;
      };
      userChrome = palette + iconVars + builtins.readFile ../../assets/thunderbird/userChrome.css;
      userContent = palette + builtins.readFile ../../assets/thunderbird/userContent.css;
    };
  };
}
