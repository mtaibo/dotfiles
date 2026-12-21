{ pkgs, ... }:
let
  # `mouse reset` (modules/home/desktop/mouse.nix): unplugs and replugs every
  # Logitech USB receiver in software. The Lightspeed receiver (046d:c539)
  # sometimes loses the mouse (the kernel logs "logi_dj_hidpp_event: invalid
  # device index:0" and Hyprland sees no pointer); this brings it back without
  # touching the cable. Writing to sysfs needs root, so it goes through sudo.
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
  environment.systemPackages = [ mouseReset ];
  security.sudo.extraRules = [{
    groups = [ "users" ];
    commands = [{
      command = "/run/current-system/sw/bin/mouse-reset";
      options = [ "NOPASSWD" ];
    }];
  }];
}
