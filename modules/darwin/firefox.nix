# Firefox on the Mac, themed like the NixOS desktop's. The Mac has no Stylix of
# its own, so this brings in its Home Manager module with every target off
# except Firefox, fed the same palette, fonts and glass opacity.
{ config, pkgs, pkgsUnstable, lib, inputs, ... }:
let
  profileDir = "Library/Application Support/Firefox/Profiles/default";
  theme = inputs.firefox-gnome-theme;
  # Pages are drawn by sandboxed processes that may only read inside the
  # profile, not /nix/store: a linked userContent.css, or one importing the
  # theme from the store, is ignored and pages keep their opaque background.
  # So it and the theme it imports are real files in the profile instead.
  userContent = pkgs.writeText "userContent.css" (builtins.replaceStrings
    [ "${theme}/" ] [ "firefox-gnome-theme/" ]
    config.programs.firefox.profiles.default.userContent);
  # Mozilla's app with our autoconfig scripts inside (assets/firefox: the
  # favourites button, and the glass kept to blank tabs), left with Mozilla's
  # signature. The two added files break the seal on its resources, but macOS
  # still opens it (it isn't quarantined) and keeps what only that signature
  # brings: the passkeys entitlement and access to
  # ~/Library/Application Support/Firefox, which macOS ties to Mozilla's team.
  # Signing it again locally loses both (no passkeys, and "Close Firefox" on
  # every start), and so does touching Info.plist, which the executable's
  # signature covers (macOS won't open it).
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
    { echo "// First line must be a comment"; cat ${../../assets/firefox/favorites-button.js} ${../../assets/firefox/glass-tabs.js}; } \
      > $app/Contents/Resources/mozilla.cfg
  '';
in {
  imports = [
    inputs.stylix.homeModules.stylix
    ../home/browsers/firefox-theme.nix
  ];

  # Mozilla's own build. nixpkgs' firefox is a script that runs the
  # binary of another Firefox.app in the store, so when opened from Spotlight or
  # the Dock macOS sees two copies and Firefox refuses to start ("Close
  # Firefox"). Home Manager would wrap it the same way, so it only writes the
  # profile and the policies (macOS defaults, org.mozilla.firefox).
  programs.firefox = {
    package = null;
    # Passwords and passkeys come from the Mac's Keychain (Passwords app):
    # passkeys through macOS itself, passwords through Apple's add-on, which
    # talks to the Passwords app through the bridge macOS ships
    # (/Library/Application Support/Mozilla/NativeMessagingHosts).
    policies.ExtensionSettings."password-manager-firefox-extension@apple.com" = {
      install_url = "https://addons.mozilla.org/firefox/downloads/latest/icloud-passwords/latest.xpi";
      installation_mode = "force_installed";
      default_area = "navbar";
      private_browsing = true;
    };
  };
  home.packages = [ firefoxApp ];

  # Mozilla's build gives each install its own profile and, on first start,
  # writes that choice into profiles.ini, which here is read-only in the store:
  # Firefox then says "Profile Missing". Writing it ahead points this install
  # at our profile. The id is a hash of the app's path, so it holds while the
  # app stays in ~/Applications/Home Manager Apps.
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

  stylix = {
    enable = true;
    autoEnable = false;
    polarity = "dark";
    base16Scheme = import ../palette.nix;
    # Same as modules/nixos/desktop/stylix.nix.
    fonts = {
      sansSerif = { package = pkgs.inter; name = "Inter"; };
      serif = { package = pkgs.inter; name = "Inter"; };
      monospace = { package = pkgs.nerd-fonts.fira-code; name = "FiraCode Nerd Font Mono"; };
      sizes = { applications = 11; desktop = 11; popups = 11; terminal = 15; };
    };
    opacity.terminal = 0.7;
  };

  # Home Manager copies the app in fresh on every switch and Spotlight indexes
  # it half-way (no bundle id), so it doesn't show up in search: reindex it.
  home.activation.indexFirefox = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    FIREFOX_APP="$HOME/Applications/Home Manager Apps/Firefox.app"
    if [ -d "$FIREFOX_APP" ]; then
      $DRY_RUN_CMD touch "$FIREFOX_APP"
      $DRY_RUN_CMD /usr/bin/mdimport "$FIREFOX_APP" 2>/dev/null || true
    fi
  '';
}
