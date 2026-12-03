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

  # The external monitor (a 27" Samsung at 1080p) is the only screen this
  # laptop uses, and at the desktop's sizes everything looked too big on it.
  # Hyprland's scale below 1 confused waybar and the wallpaper (the bar
  # centred as if it were still 1920 wide), so the sizes are lowered instead.
  stylix.fonts.sizes = lib.mkForce {
    applications = 10;
    desktop = 10;
    popups = 10;
    terminal = 11;
  };

  home-manager.sharedModules = [{
    home.packages = [ laptop-screen ];
    wayland.windowManager.hyprland.settings = {
      exec-once = [ "laptop-screen" ];
      general = {
        gaps_in = lib.mkForce 4;
        gaps_out = lib.mkForce 8;
      };
    };

    # Firefox ignores the font sizes above. The desktop's 1.2 is for its 27"
    # at 1440p; this one has 3/4 of the pixels on the same size, so 0.9.
    programs.firefox.profiles.default.settings."layout.css.devPixelsPerPx" = lib.mkForce "0.9";

    programs.waybar.settings.main.tray.icon-size = lib.mkForce 16;
    # After the bar's own style, so these win.
    programs.waybar.style = lib.mkAfter ''
      * { font-size: 14px; }
      #custom-clock, #custom-temps, #custom-leds, #custom-minecraft, #tray,
      #custom-bluetooth, #custom-language, #workspaces,
      #custom-notifications, #pulseaudio, #custom-media {
        padding: 8px 14px;
      }
      #workspaces { padding: 5px 9px; }
      #workspaces button { padding: 2px 6px; }
      #workspaces button.active { padding: 2px 10px; }
    '';
  }];
}
