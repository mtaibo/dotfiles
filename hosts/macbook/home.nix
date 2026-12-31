{ lib, pkgs, ... }: {
  imports = [
    ../../modules/home
    ../../modules/home/browsers/password-managers.nix
    ../../modules/home/dev.nix
    ../../modules/home/blender.nix
    ../../modules/home/thunderbird.nix
    ../../tools/desktop
    ../../tools/mac
    ../../tools/dot-bridge
    ../../modules/home/browsers/firefox-darwin.nix
    ../../modules/home/darwin/swift-apps.nix
  ];

  home.homeDirectory = lib.mkForce "/Users/migueltaibo";

  home.file."Library/Services/OpenKittyFullscreen.workflow".source =
    ../../assets/macos/OpenKittyFullscreen.workflow;

  # Over SSH, macOS's zsh looks up the terminal before TERMINFO_DIRS is set and never
  # looks again; ~/.terminfo is always searched. macOS names the folder in hex (78 = x).
  home.file.".terminfo/78/xterm-kitty".source = "${pkgs.kitty.terminfo}/share/terminfo/78/xterm-kitty";

  # Update Kitty's icon and refresh the Dock only when the icon actually changed.
  home.activation.setKittyIcon = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    KITTY_APP="$HOME/Applications/Home Manager Apps/kitty.app"
    ICON_DST="$KITTY_APP/Contents/Resources/kitty.icns"
    if [ -d "$KITTY_APP" ] && ! cmp -s ${../../assets/macos/kitty-icon.icns} "$ICON_DST" 2>/dev/null; then
      $DRY_RUN_CMD cp ${../../assets/macos/kitty-icon.icns} "$ICON_DST"
      $DRY_RUN_CMD touch "$KITTY_APP"
      $DRY_RUN_CMD rm -f /var/folders/*/*/*/com.apple.dock.iconcache 2>/dev/null || true
      $DRY_RUN_CMD killall Dock 2>/dev/null || true
    fi
  '';

  home.activation.registerKittyShortcut = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD /usr/libexec/PlistBuddy -c "Add NSServicesStatus:'(Open Kitty Fullscreen - runWorkflowAsService - com.migueltaibo.OpenKittyFullscreen)' dict" \
      ~/Library/Preferences/pbs.plist 2>/dev/null || true
    $DRY_RUN_CMD /usr/libexec/PlistBuddy -c "Add NSServicesStatus:'(Open Kitty Fullscreen - runWorkflowAsService - com.migueltaibo.OpenKittyFullscreen)':key_equivalent string @K" \
      ~/Library/Preferences/pbs.plist 2>/dev/null || \
      $DRY_RUN_CMD /usr/libexec/PlistBuddy -c "Set NSServicesStatus:'(Open Kitty Fullscreen - runWorkflowAsService - com.migueltaibo.OpenKittyFullscreen)':key_equivalent @K" \
      ~/Library/Preferences/pbs.plist 2>/dev/null || true
    $DRY_RUN_CMD killall pbs 2>/dev/null || true
  '';

  # His own computers are in modules/home/ssh.nix.
  programs.ssh.matchBlocks."fic" = {
    hostname = "10.11.28.50";
    user = "miguel.taibo.perez@udc.es";
  };
}
