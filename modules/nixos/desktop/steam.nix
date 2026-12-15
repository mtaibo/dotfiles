{ config, lib, pkgs, ... }:
let
  users = config.dotfiles.steam.users;
  names = lib.attrNames users;

  # While a game runs, the CPU package is limited to 90 W; the previous
  # limits are saved and put back when it ends. Far Cry 5 on the desktop's
  # 13700K sat at its 110 W limit with the package at 90–94 °C. A 4.9 GHz
  # clock cap (what this did before) barely changed that: power is what
  # heats it (brain: projects/dotfiles/desktop-cooling.md, test 6). Does nothing without RAPL.
  cpuGameCap = pkgs.writeShellApplication {
    name = "cpu-game-cap";
    # gamemoded's PATH only has pkexec: without this, `cat` wasn't found
    # (exit 127) and the old clock cap never applied.
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      rapl=/sys/class/powercap/intel-rapl:0
      saved=/run/cpu-game-cap
      # Undo the old clock cap if it is still set.
      for p in /sys/devices/system/cpu/cpufreq/policy*; do
        cat "$p/cpuinfo_max_freq" > "$p/scaling_max_freq"
      done
      [ -d "$rapl" ] || exit 0
      if [ "''${1:-}" = on ]; then
        [ -e "$saved" ] || cat "$rapl"/constraint_{0,1}_power_limit_uw > "$saved"
        for c in 0 1; do echo 90000000 > "$rapl/constraint_''${c}_power_limit_uw"; done
      elif [ -e "$saved" ]; then
        { read -r pl1; read -r pl2; } < "$saved"
        echo "$pl1" > "$rapl/constraint_0_power_limit_uw"
        echo "$pl2" > "$rapl/constraint_1_power_limit_uw"
        rm "$saved"
      fi
    '';
  };
  cap = "/run/wrappers/bin/sudo -n ${cpuGameCap}/bin/cpu-game-cap";

  # `ubisoft-quiet gamemoderun %command%` in a Ubisoft game's launch
  # options: when the game's .exe exits, close Ubisoft Connect too, which
  # otherwise stays open and keeps Steam showing the game as running. The
  # .exe exits and comes back once at launch (it starts Ubisoft Connect,
  # which relaunches it), so it only counts as closed after 30 s gone.
  #
  # Keyboard focus fix: Wine's X11 driver defaults to UseTakeFocus=Y
  # (WM_HINTS.input=False + WM_TAKE_FOCUS). Under Hyprland/XWayland, Wine
  # often drops WM_TAKE_FOCUS during fullscreen transitions or while the
  # hidden Ubisoft Connect window is still the prefix's foreground window,
  # leaving keyboard input dead even though Hyprland shows the game as
  # active. Setting UseTakeFocus=N in the prefix's user.reg before launch
  # flips WM_HINTS.input=True so Hyprland calls XSetInputFocus directly
  # and Wine's FocusIn handler updates its foreground window. As a safety
  # net, while the game window is active in Hyprland, if X11's actual
  # XGetInputFocus is still on another PID, push it straight to the game
  # with xdotool (no workspace bounce).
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
        running() { pgrep -x "$comm" > /dev/null; }
        sync_focus() {
          [ -n "''${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || return 0
          [ -n "''${DISPLAY:-}" ] || return 0
          local win gpid fwin fpid xwin
          win=$(hyprctl activewindow -j 2> /dev/null) || return 0
          gpid=$(jq -r 'if .xwayland and (.pid // 0) > 0 then .pid else empty end' <<< "$win")
          [ -n "$gpid" ] || return 0
          case $'\n'"$(pgrep -x "$comm" || true)"$'\n' in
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
        pkill -f 'Ubisoft Game Launcher' || true
      fi
      wait "$pid"
    '';
  };

  # `refresh-rate 120 gamemoderun mangohud %command%` in a game's launch
  # options: the focused monitor runs at that refresh rate (same resolution,
  # position and scale) while the game is open and goes back to its
  # preferred mode when it exits. Horizon Forbidden West uses it to lock
  # DLSS Frame Generation at 120 (60 real): the cap comes from VSync against
  # 120 Hz, since MangoHud's limiter fought frame generation and stuttered
  # (brain: projects/dotfiles/horizon-forbidden-west.md).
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
        # Steam stops a game with SIGTERM: exit through the trap above.
        trap 'exit 143' TERM INT HUP
      fi
      "$@"
    '';
  };
in {
  # One Steam library for every account, so a game installed by one is
  # installed for all. The files live once in /srv/steam (root only); each
  # user sees it at ~/games/steam through an idmapped bind mount, with root's
  # files shown as theirs, so Steam can update a game the other account
  # installed. It was bindfs (FUSE) before, which capped reads at ~800 MB/s;
  # idmapping is done by the kernel. (UIDs given here because reading
  # users.users from fileSystems recurses.)
  options.dotfiles.steam.users = lib.mkOption {
    type = lib.types.attrsOf lib.types.int;
    default = { };
    description = "Accounts (name to UID) that share the Steam library.";
  };

  # Each list becomes one gamemode hook script, so a host can
  # chain its own commands after the power cap (the laptop's performance
  # profile, hosts/laptop/performance.nix).
  options.dotfiles.gamemode = {
    start = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Extra commands run when a game starts gamemode.";
    };
    end = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Extra commands run when gamemode ends.";
    };
  };

  config = {
    # Steam with its FHS runtime; 32-bit graphics come from nvidia.nix.
    programs.steam = {
      enable = true;
      remotePlay.openFirewall = true;
      localNetworkGameTransfers.openFirewall = true;
      package = pkgs.steam.override {
        extraEnv = {
          # NVIDIA's API inside Proton, so games offer DLSS, Frame Generation
          # and Reflex; the DLSS upgrade swaps a game's bundled DLSS for the
          # latest one.
          PROTON_ENABLE_NVAPI = "1";
          PROTON_DLSS_UPGRADE = "1";
          # Keep compiled shaders instead of trimming the cache at 1 GB, so big
          # games don't recompile them (and stutter) on every launch.
          __GL_SHADER_DISK_CACHE_SKIP_CLEANUP = "1";
        };
      };
    };

    # The DualSense touchpad shows up as a touchpad and moves the cursor; hide
    # it from libinput (Hyprland) only. Steam reads the controller over hidraw,
    # so the touchpad still works inside games. Over USB it's named "Sony
    # Interactive Entertainment DualSense…", over Bluetooth just "DualSense…".
    services.udev.extraRules = ''
      ACTION=="add|change", KERNEL=="event[0-9]*", ATTRS{name}=="*DualSense Wireless Controller Touchpad", ENV{LIBINPUT_IGNORE_DEVICE}="1"
    '';

    # `mangohud %command%` in a game's launch options: FPS, GPU and CPU load
    # overlay, to see which one holds a game back.
    environment.systemPackages = [ pkgs.mangohud ubisoftQuiet refreshRate ];

    # `gamemoderun %command%` in a game's launch options: performance CPU
    # governor, higher priority and the power cap above while it runs.
    programs.gamemode = {
      enable = true;
      settings.general.renice = 10;
      # One script per hook: gamemode cuts long ini lines short, and the
      # chained store paths got the laptop's `powerprofilesctl` cut in half
      # (exit 127, the performance profile never applied).
      settings.custom = {
        start = toString (pkgs.writeShellScript "gamemode-start"
          (lib.concatLines ([ "${cap} on" ] ++ config.dotfiles.gamemode.start)));
        end = toString (pkgs.writeShellScript "gamemode-end"
          (lib.concatLines ([ "${cap} off" ] ++ config.dotfiles.gamemode.end)));
      };
    };
    # gamemoded runs as the player, so the cap goes through sudo.
    security.sudo.extraRules = [{
      groups = [ "gamemode" ];
      commands = [{
        command = "${cpuGameCap}/bin/cpu-game-cap";
        options = [ "NOPASSWD" ];
      }];
    }];

    # No swap partition: when a big game fills RAM (the laptop has 16 GB),
    # compressed swap in RAM keeps it from stuttering or being killed. With
    # 32 GB on the desktop it sits unused and costs nothing.
    zramSwap.enable = true;

    fileSystems = lib.mapAttrs' (name: uid: lib.nameValuePair "/home/${name}/games/steam" {
      device = "/srv/steam";
      fsType = "none";
      options = [
        "bind" "X-mount.idmap=u:0:${toString uid}:1 g:0:100:1" "nofail"
      ];
    }) users;

    # Steam puts the library one level down, in ~/games/steam/SteamLibrary.
    # Proton prefixes (saves, settings) and shader caches stay per user:
    # compatdata and shadercache are relative links that, seen from
    # ~/games/steam/SteamLibrary/steamapps, land in ~/games. Wine refuses a
    # prefix owned by someone else, and each Steam client keeps its own record
    # of the shader cache, so a shared one is downloaded and reprocessed every
    # time the other account plays.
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
