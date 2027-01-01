# macOS Firefox integration: Mozilla's own signed bundle (preserving passkeys
# and Application Support/Firefox access) with autoconfig scripts, iCloud
# Passwords, Stylix theming (shared via modules/common/stylix.nix) and
# sandbox-readable userContent.css. Auto-imported by firefox.nix on Darwin.
{ config, pkgs, pkgsUnstable, lib, inputs, ... }:
let
  profileDir = "Library/Application Support/Firefox/Profiles/default";
  theme = inputs.firefox-gnome-theme;
  stylixBase = import ../../common/stylix.nix pkgs;

  # The glass follows kitty's: same blur radius and opacity.
  kitty = config.programs.kitty.settings;
  macosBlur = pkgs.replaceVars ../../../assets/firefox/macos-blur.js {
    blurRadius = toString kitty.background_blur;
  };

  userContent = pkgs.writeText "userContent.css" (builtins.replaceStrings
    [ "${theme}/" ] [ "firefox-gnome-theme/" ]
    config.programs.firefox.profiles.default.userContent);

  # Keep Mozilla's signature intact (never re-sign or edit Info.plist) so
  # passkeys and ~/Library/Application Support/Firefox keep working.
  firefoxApp = let
    unwrapped = pkgsUnstable.firefox-bin-unwrapped;
  in pkgs.runCommand "firefox-${unwrapped.version}" { } ''
    mkdir -p $out/Applications
    cp -R ${unwrapped}/Applications/Firefox.app $out/Applications/
    app=$out/Applications/Firefox.app
    chmod -R u+w $app
    mkdir -p $app/Contents/Resources/defaults/pref
    cat > $app/Contents/Resources/defaults/pref/autoconfig.js <<'EOF'
    pref("general.config.filename", "mozilla.cfg");
    pref("general.config.obscure_value", 0);
    pref("general.config.sandbox_enabled", false);
    EOF
    {
      echo "// First line must be a comment"
      cat ${../../../assets/firefox/glass-tabs.js} ${../../../assets/firefox/macos-onepassword.js} ${macosBlur}
    } > $app/Contents/Resources/mozilla.cfg
    # Its Info.plist already asks for AppIcon, so the icon changes without touching it.
    cp ${../../../assets/macos/icons/firefox/Assets.car} $app/Contents/Resources/Assets.car
  '';
in {
  imports = [
    inputs.stylix.homeModules.stylix
    ./firefox-theme.nix
  ];

  programs.firefox = {
    package = null;
    policies.ExtensionSettings."password-manager-firefox-extension@apple.com" = {
      install_url = "https://addons.mozilla.org/firefox/downloads/latest/icloud-passwords/latest.xpi";
      installation_mode = "force_installed";
      default_area = "navbar";
      private_browsing = true;
    };
  };
  home.packages = [ firefoxApp ];

  home.activation.firefoxUserContent = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    dir="$HOME/${profileDir}/chrome"
    $DRY_RUN_CMD mkdir -p "$dir"
    $DRY_RUN_CMD rm -rf "$dir/firefox-gnome-theme" "$dir/userContent.css"
    $DRY_RUN_CMD cp -R ${theme} "$dir/firefox-gnome-theme"
    $DRY_RUN_CMD cp ${userContent} "$dir/userContent.css"
    $DRY_RUN_CMD chmod -R u+w "$dir/firefox-gnome-theme" "$dir/userContent.css"
  '';

  home.file = let
    install = "32BFF25190AAD7E0";
    choice = { Default = "Profiles/default"; Locked = 1; };
  in {
    "${profileDir}/chrome/userContent.css".enable = lib.mkForce false;
    "Library/Application Support/Firefox/profiles.ini".text = lib.mkForce
      (lib.generators.toINI { } {
        General.StartWithLastProfile = 1;
        Profile0 = { Name = "default"; IsRelative = 1; Path = "Profiles/default"; Default = 1; };
        "Install${install}" = choice;
      });
    "Library/Application Support/Firefox/installs.ini".text =
      lib.generators.toINI { } { ${install} = choice; };
  };

  stylix = stylixBase // {
    enable = true;
    autoEnable = false;
    opacity = stylixBase.opacity // { terminal = builtins.fromJSON kitty.background_opacity; };
  };

  home.activation.indexFirefox = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    FIREFOX_APP="$HOME/Applications/Home Manager Apps/Firefox.app"
    if [ -d "$FIREFOX_APP" ]; then
      $DRY_RUN_CMD touch "$FIREFOX_APP"
      $DRY_RUN_CMD /usr/bin/mdimport "$FIREFOX_APP" 2>/dev/null || true
    fi
  '';
}
