{ config, lib, pkgs, ... }:
let
  users = config.dotfiles.steam.users;
  names = lib.attrNames users;

  # `ubisoft-quiet gamemoderun %command%` in a Ubisoft game's launch options:
  # disables Wine's UseTakeFocus so Hyprland/XWayland keyboard focus doesn't die
  # on fullscreen transitions, syncs X11 focus if needed, and closes Ubisoft
  # Connect 30 s after the game exits.
  ubisoftQuiet = pkgs.writeShellApplication {
    name = "ubisoft-quiet";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.diffutils
      pkgs.gawk
      pkgs.procps
      pkgs.jq
      pkgs.xdotool
      config.programs.hyprland.package
    ];
    text = ''
      disable_take_focus() {
        local reg="''${STEAM_COMPAT_DATA_PATH:-}/pfx/user.reg"
        [ -f "$reg" ] || return 0
        local tmp
        tmp=$(mktemp "''${reg}.XXXXXX") || return 0
        if awk '
          BEGIN { in_sec = 0; seen_sec = 0; set_val = 0 }
          /^\[/ {
            if (in_sec && !set_val) { print "\"UseTakeFocus\"=\"N\""; set_val = 1 }
            in_sec = ($0 ~ /^\[Software\\\\Wine\\\\X11 Driver\]( |$)/)
            if (in_sec) seen_sec = 1
          }
          in_sec && !set_val && /^[[:space:]]*$/ {
            print "\"UseTakeFocus\"=\"N\""
            set_val = 1
          }
          in_sec && /^"UseTakeFocus"=/ {
            print "\"UseTakeFocus\"=\"N\""
            set_val = 1
            next
          }
          { print }
          END {
            if (in_sec && !set_val) print "\"UseTakeFocus\"=\"N\""
            else if (!seen_sec) {
              print ""
              print "[Software\\\\Wine\\\\X11 Driver]"
              print "\"UseTakeFocus\"=\"N\""
            }
          }
        ' "$reg" > "$tmp"; then
          if cmp -s "$tmp" "$reg"; then
            rm -f "$tmp"
          else
            mv "$tmp" "$reg"
          fi
        else
          rm -f "$tmp"
        fi
      }

      disable_take_focus || true

      exe=""
      for a in "$@"; do
        case "$a" in *.exe | *.EXE) exe=$(basename "$a") ;; esac
      done
      "$@" &
      pid=$!
      if [ -n "$exe" ]; then
        comm=''${exe:0:15}
        uid=$(id -u)
        running() { pgrep -u "$uid" -x "$comm" > /dev/null; }
        sync_focus() {
          [ -n "''${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || return 0
          [ -n "''${DISPLAY:-}" ] || return 0
          local win gpid fwin fpid xwin
          win=$(hyprctl activewindow -j 2> /dev/null) || return 0
          gpid=$(jq -r 'if .xwayland and (.pid // 0) > 0 then .pid else empty end' <<< "$win")
          [ -n "$gpid" ] || return 0
          case $'\n'"$(pgrep -u "$uid" -x "$comm" || true)"$'\n' in
            *$'\n'"$gpid"$'\n'*) ;;
            *) return 0 ;;
          esac
          fwin=$(xdotool getwindowfocus 2> /dev/null || true)
          fpid=""
          if [ -n "$fwin" ]; then
            fpid=$(xdotool getwindowpid "$fwin" 2> /dev/null || true)
          fi
          [ "$fpid" = "$gpid" ] && return 0
          xwin=$(xdotool search --onlyvisible --pid "$gpid" 2> /dev/null | tail -n 1 || true)
          [ -n "$xwin" ] || return 0
          xdotool windowfocus "$xwin" 2> /dev/null || true
        }
        seen=0
        while kill -0 "$pid" 2> /dev/null; do
          if running; then seen=1; sync_focus || true
          elif [ "$seen" = 1 ]; then
            gone=0
            while ! running && [ "$gone" -lt 30 ]; do sleep 1; gone=$((gone + 1)); done
            running || break
          fi
          sleep 2
        done
        pkill -u "$uid" -f 'Ubisoft Game Launcher' || true
      fi
      wait "$pid"
    '';
  };

  # `refresh-rate 120 gamemoderun mangohud %command%`: temporarily sets the
  # focused Hyprland monitor to that refresh rate and restores preferred mode on
  # exit (used by Horizon Forbidden West for 120 Hz DLSS Frame Generation).
  refreshRate = pkgs.writeShellApplication {
    name = "refresh-rate";
    runtimeInputs = [ pkgs.jq config.programs.hyprland.package ];
    text = ''
      hz=$1
      shift
      mon=""
      if [ -n "''${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
        mon=$(hyprctl monitors -j | jq -r 'map(select(.focused)) | first // empty
          | "\(.name) \(.width)x\(.height) \(.x)x\(.y) \(.scale)"') || mon=""
      fi
      if [ -n "$mon" ]; then
        read -r name mode pos scale <<< "$mon"
        hyprctl keyword monitor "$name,$mode@$hz,$pos,$scale" > /dev/null || true
        trap 'hyprctl keyword monitor "$name,preferred,$pos,$scale" > /dev/null || true' EXIT
        trap 'exit 143' TERM INT HUP
      fi
      "$@"
    '';
  };
  # Run Windows tools (winetricks) inside Proton's Wine via steam-run FHS.
  winetricks = pkgs.writeShellScriptBin "winetricks" ''
    real=${pkgs.winetricks}/bin/winetricks
    if [ -z "''${WINE:-}" ]; then
      for proton in \
        "''${PROTONPATH:-}" \
        "$HOME/games/steam/SteamLibrary/steamapps/common/Proton - Experimental" \
        "$HOME/.local/share/Steam/steamapps/common/Proton - Experimental"; do
        if [ -n "$proton" ] && [ -x "$proton/files/bin/wine" ]; then
          export WINE="$proton/files/bin/wine"
          export WINESERVER="$proton/files/bin/wineserver"
          if command -v steam-run >/dev/null 2>&1; then
            exec steam-run "$real" "$@"
          fi
          break
        fi
      done
    fi
    exec "$real" "$@"
  '';
in {
  options.dotfiles.steam.users = lib.mkOption {
    type = lib.types.attrsOf lib.types.int;
    default = { };
    description = "Accounts (name to UID) that share the Steam library.";
  };

  # Each list becomes one gamemode hook script, so hosts register their own
  # hardware hooks (desktop's CPU power cap, laptop's performance profile).
  options.dotfiles.gamemode = {
    start = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Commands run when a game starts gamemode.";
    };
    end = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Commands run when gamemode ends.";
    };
  };

  config = {
    programs.steam = {
      enable = true;
      remotePlay.openFirewall = true;
      localNetworkGameTransfers.openFirewall = true;
      package = pkgs.steam.override {
        # The theme gets in through Chromium's debugging port (home/desktop/steam.nix).
        # It only listens on this computer, one per account so that two sessions
        # don't clash, but any program running here can use it.
        extraArgs = "-cef-enable-debugging -devtools-port $((37080 + UID))";
        extraEnv = {
          PROTON_ENABLE_NVAPI = "1";
          PROTON_DLSS_UPGRADE = "1";
          __GL_SHADER_DISK_CACHE_SKIP_CLEANUP = "1";
        };
      };
    };

    # Ignore the DualSense touchpad in libinput (Hyprland); games still read it
    # directly over hidraw.
    services.udev.extraRules = ''
      ACTION=="add|change", KERNEL=="event[0-9]*", ATTRS{name}=="*DualSense Wireless Controller Touchpad", ENV{LIBINPUT_IGNORE_DEVICE}="1"
    '';

    environment.systemPackages = [
      pkgs.mangohud
      pkgs.umu-launcher
      winetricks
      ubisoftQuiet
      refreshRate
    ];

    programs.gamemode = {
      enable = true;
      settings.general.renice = 10;
      settings.custom = lib.mkIf (config.dotfiles.gamemode.start != [ ] || config.dotfiles.gamemode.end != [ ]) {
        start = toString (pkgs.writeShellScript "gamemode-start"
          (lib.concatLines config.dotfiles.gamemode.start));
        end = toString (pkgs.writeShellScript "gamemode-end"
          (lib.concatLines config.dotfiles.gamemode.end));
      };
    };

    # Shared /srv/steam library exposed per user via kernel idmapped bind mounts,
    # keeping Proton prefixes and shader caches per user via relative symlinks.
    fileSystems = lib.mapAttrs' (name: uid: lib.nameValuePair "/home/${name}/games/steam" {
      device = "/srv/steam";
      fsType = "none";
      options = [
        "bind" "X-mount.idmap=u:0:${toString uid}:1 g:0:100:1" "nofail"
      ];
    }) users;

    systemd.tmpfiles.rules = [
      "d /srv/steam 0700 root root -"
      "d /srv/steam/SteamLibrary 0755 root root -"
      "d /srv/steam/SteamLibrary/steamapps 0755 root root -"
      "L+ /srv/steam/SteamLibrary/steamapps/compatdata - - - - ../../../proton"
      "L+ /srv/steam/SteamLibrary/steamapps/shadercache - - - - ../../../shadercache"
    ] ++ lib.concatMap (name: [
      "d /home/${name}/games 0755 ${name} users -"
      "d /home/${name}/games/proton 0755 ${name} users -"
      "d /home/${name}/games/shadercache 0755 ${name} users -"
    ]) names;
  };
}
