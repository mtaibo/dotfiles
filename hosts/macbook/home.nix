{ lib, pkgs, ... }: {
  imports = [
    ../../modules/home
    ../../modules/home/dev.nix
    ../../modules/home/browsers/firefox-darwin.nix
    ../../modules/home/darwin/blender.nix
    ../../modules/home/darwin/swift-apps.nix
  ];

  home.homeDirectory = lib.mkForce "/Users/migueltaibo";

  home.file."Library/Services/OpenKittyFullscreen.workflow".source =
    ../../assets/macos/OpenKittyFullscreen.workflow;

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

  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;
    matchBlocks = {
      "tphome" = {
        hostname = "tp.home";
        user = "migueltaibo";
        identityFile = "~/.ssh/tphome";
      };
      "desktop" = {
        hostname = "desktop";
        user = "migueltaibo";
        identityFile = "~/.ssh/tphome";
      };
      "fic" = {
        hostname = "10.11.28.50";
        user = "miguel.taibo.perez@udc.es";
      };
    };
  };

  # `desktop on [miguel|pablo]` / `off` / `status`: wakes and shuts down the
  # NixOS desktop remotely via tphome + Tailscale.
  home.packages = [
    (pkgs.writeShellScriptBin "desktop" ''
      set -u
      up() { /usr/bin/nc -z -G 2 desktop 47989 >/dev/null 2>&1; }
      case "''${1:-status}" in
        on)
          if up; then echo "El sobremesa ya está encendido."; exit 0; fi
          ssh tphome "~/.nix-profile/bin/wol desktop ''${2:-miguel}" >/dev/null || exit 1
          printf "Encendiendo el sobremesa"
          for _ in $(seq 60); do
            if up; then printf "\nListo: Sunshine responde en desktop.\n"; exit 0; fi
            printf "."; sleep 3
          done
          printf "\nNo responde tras 3 min (¿BIOS sin Wake on LAN, o Tailscale?).\n"; exit 1 ;;
        off)
          up || { echo "El sobremesa ya está apagado."; exit 0; }
          ssh desktop systemctl poweroff && echo "Apagando el sobremesa." ;;
        status)
          if up; then echo "Encendido."; else echo "Apagado (o sin conexión)."; fi ;;
        *) echo "uso: desktop on [miguel|pablo] | off | status" >&2; exit 2 ;;
      esac
    '')
  ];
}
