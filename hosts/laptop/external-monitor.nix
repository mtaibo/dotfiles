# With a monitor plugged in (HDMI or any other port) the picture goes only to
# it: the laptop screen switches off, so it isn't drawn twice and its panel
# goes dark. Unplug it and the laptop screen comes back. Hyprland's monitor
# rules can't depend on what else is connected, so a small watcher listens to
# Hyprland's events and flips the rule at runtime.
#
# The HDMI port is wired to the NVIDIA card, not the Intel one. The login
# screen's compositor (weston) only opens one card, by default Intel's, so
# with the laptop panel off it found no screen and quit, leaving a black
# screen until switching to another console. It is now started on the card
# that has a screen connected.
{ options, lib, pkgs, ... }:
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
  weston-on-connected-gpu = pkgs.writeShellApplication {
    name = "weston-on-connected-gpu";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      # The NVIDIA card can show up a moment after the greeter starts.
      card=""
      for _ in $(seq 20); do
        for status in /sys/class/drm/card*-*/status; do
          if [ "$(cat "$status")" = connected ]; then
            connector=''${status#/sys/class/drm/}
            card=''${connector%%-*}
            break 2
          fi
        done
        sleep 0.5
      done
      if [ -n "$card" ]; then
        exec "$1" --drm-device="$card" "''${@:2}"
      fi
      exec "$@"
    '';
  };
in {
  services.displayManager.sddm.wayland.compositorCommand = lib.mkForce
    "${weston-on-connected-gpu}/bin/weston-on-connected-gpu ${options.services.displayManager.sddm.wayland.compositorCommand.default}";

  home-manager.sharedModules = [{
    home.packages = [ laptop-screen ];
    wayland.windowManager.hyprland.settings.exec-once = [ "laptop-screen" ];
  }];
}
