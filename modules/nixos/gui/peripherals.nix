{ pkgs, ... }:
let
  # `mouse reset` (modules/home/desktop/mouse.nix): unplugs and replugs every
  # Logitech USB receiver in software when the Lightspeed receiver (046d:c539)
  # loses the mouse under Hyprland.
  mouseReset = pkgs.writeShellApplication {
    name = "mouse-reset";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      found=0
      for d in /sys/bus/usb/devices/*; do
        [ -f "$d/idVendor" ] && [ -f "$d/product" ] || continue
        [ "$(cat "$d/idVendor")" = 046d ] || continue
        case "$(cat "$d/product")" in *Receiver*) ;; *) continue ;; esac
        echo 0 > "$d/authorized"
        sleep 1
        echo 1 > "$d/authorized"
        echo "receptor reiniciado ($(basename "$d"))"
        found=1
      done
      [ "$found" = 1 ] || { echo "no hay ningún receptor Logitech conectado" >&2; exit 1; }
    '';
  };
in {
  # The G502 Lightspeed's hi-res wheel makes libinput drop the first notch
  # after a change of direction; scroll with plain wheel events instead.
  environment.etc."libinput/local-overrides.quirks".text = ''
    [Logitech G502 Lightspeed]
    MatchVendor=0x046D
    MatchProduct=0x407F
    AttrEventCode=-REL_WHEEL_HI_RES;-REL_HWHEEL_HI_RES;
  '';

  environment.systemPackages = [ mouseReset ];
  security.sudo.extraRules = [{
    groups = [ "users" ];
    commands = [{
      command = "/run/current-system/sw/bin/mouse-reset";
      options = [ "NOPASSWD" ];
    }];
  }];
}
