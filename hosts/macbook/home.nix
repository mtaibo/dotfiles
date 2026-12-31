{ lib, pkgs, ... }: {
  imports = [
    ../../modules/home
    ../../modules/home/browsers/password-managers.nix
    ../../tools/keys
    ../../modules/home/dev.nix
    ../../modules/home/blender.nix
    ../../modules/home/thunderbird.nix
    ../../tools/desktop
    ../../tools/mac
    ../../tools/dot-bridge
    ../../modules/home/browsers/firefox-darwin.nix
    ../../modules/home/darwin/app-icons.nix
    ../../modules/home/darwin/swift-apps.nix
  ];

  home.homeDirectory = lib.mkForce "/Users/migueltaibo";

  home.file."Library/Services/OpenKittyFullscreen.workflow".source =
    ../../assets/macos/OpenKittyFullscreen.workflow;

  # Over SSH, macOS's zsh looks up the terminal before TERMINFO_DIRS is set and never
  # looks again; ~/.terminfo is always searched. macOS names the folder in hex (78 = x).
  home.file.".terminfo/78/xterm-kitty".source = "${pkgs.kitty.terminfo}/share/terminfo/78/xterm-kitty";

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
