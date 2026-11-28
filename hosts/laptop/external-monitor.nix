# With a monitor plugged in (HDMI or any other port) the picture goes only to
# it: the laptop screen switches off, so it isn't drawn twice and its panel
# goes dark. Unplug it and the laptop screen comes back. Hyprland's monitor
# rules can't depend on what else is connected, so a small watcher listens to
# Hyprland's events and flips the rule at runtime.
{ pkgs, ... }:
let
  internal = "eDP-1";

  laptop-screen = pkgs.writeShellApplication {
    name = "laptop-screen";
    runtimeInputs = [ pkgs.jq pkgs.socat ];
    text = ''
      # What the config itself sets up: the laptop screen on.
      state=on

      apply() {
        if hyprctl monitors all -j \
            | jq -e --arg i "${internal}" 'any(.[]; .name != $i)' >/dev/null; then
          want=off
        else
          want=on
        fi
        [ "$want" = "$state" ] && return
        state=$want
        if [ "$want" = off ]; then
          hyprctl keyword monitor "${internal},disable"
        else
          hyprctl keyword monitor "${internal},preferred,auto,1"
        fi
      }

      apply
      socat -U - "UNIX-CONNECT:$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket2.sock" \
        | while read -r event; do
            case $event in
              monitoradded*|monitorremoved*) apply ;;
              # A reload brings back the config's rule (screen on).
              configreloaded*) state=on; apply ;;
            esac
          done
    '';
  };
in {
  home-manager.sharedModules = [{
    home.packages = [ laptop-screen ];
    wayland.windowManager.hyprland.settings.exec-once = [ "laptop-screen" ];
  }];
}
