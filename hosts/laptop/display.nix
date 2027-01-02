# External monitor setup for the laptop (27" Samsung 1080p over NVIDIA HDMI):
# starts SDDM's weston on whichever GPU has a connected display and scales
# fonts, gaps, Firefox and Waybar for 1080p.
{ options, lib, pkgs, ... }:
let
  weston-on-connected-gpu = pkgs.writeShellApplication {
    name = "weston-on-connected-gpu";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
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

  # Compact UI sizes for the 27" 1080p monitor (desktop defaults target 1440p).
  stylix.fonts.sizes = lib.mkForce {
    applications = 10;
    desktop = 10;
    popups = 10;
    terminal = 11;
  };

  home-manager.sharedModules = [{
    wayland.windowManager.hyprland.settings.general = {
      gaps_in = lib.mkForce 4;
      gaps_out = lib.mkForce 8;
    };

    programs.firefox.profiles.default.settings."layout.css.devPixelsPerPx" = lib.mkForce "0.9";

    programs.waybar.settings.main.tray.icon-size = lib.mkForce 19;
    programs.waybar.style = lib.mkAfter ''
      * { font-size: 14px; }
      #custom-clock, #custom-media { padding: 8px 14px 8px 12px; }
      #custom-recording { padding: 8px 9px; }
      #custom-temps, #custom-language, #network, #battery, #pulseaudio { padding: 4px 10px; }
      #custom-leds, #custom-minecraft, #custom-fortnite, #custom-bluetooth { padding: 4px 7px; }
      #workspaces button { padding: 4px 11px; }
      #workspaces button.active, #workspaces button.active:hover { padding: 4px 15px; }
    '';
  }];
}
