{ config, lib, pkgs, ... }:
let
  users = config.dotfiles.steam.users;
  names = lib.attrNames users;

  # While a game runs, the CPU package is limited to 90 W; the previous
  # limits are saved and put back when it ends. Far Cry 5 on the desktop's
  # 13700K sat at its 110 W limit with the package at 90–94 °C. A 4.9 GHz
  # clock cap (what this did before) barely changed that: power is what
  # heats it (docs/desktop-cooling.md, test 6). Does nothing without RAPL.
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
  # It also refocuses the game once its window shows up: Hyprland gives
  # it focus, but the keyboard kept going to the hidden Ubisoft Connect
  # window (Wine's foreground stayed there) until focus left the game and
  # came back. So it jumps to an empty workspace and back, once per .exe
  # instance, and only if the game window is the active one.
  ubisoftQuiet = pkgs.writeShellApplication {
    name = "ubisoft-quiet";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.procps
      pkgs.jq
      config.programs.hyprland.package
    ];
    text = ''
      exe=""
      for a in "$@"; do
        case "$a" in *.exe | *.EXE) exe=$(basename "$a") ;; esac
      done
      "$@" &
      pid=$!
      if [ -n "$exe" ]; then
        comm=''${exe:0:15}
        running() { pgrep -x "$comm" > /dev/null; }
        refocused=""
        refocus() {
          [ -n "''${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || return 0
          local gpid win ws addr
          gpid=$(pgrep -xo "$comm") || return 0
          [ "$gpid" != "$refocused" ] || return 0
          win=$(hyprctl activewindow -j 2> /dev/null) || return 0
          [ "$(jq -r '.pid // empty' <<< "$win")" = "$gpid" ] || return 0
          sleep 3
          ws=$(jq -r '.workspace.id' <<< "$win")
          addr=$(jq -r '.address' <<< "$win")
          hyprctl dispatch workspace empty > /dev/null || return 0
          sleep 0.3
          hyprctl dispatch workspace "$ws" > /dev/null
          hyprctl dispatch focuswindow "address:$addr" > /dev/null
          refocused=$gpid
        }
        seen=0
        while kill -0 "$pid" 2> /dev/null; do
          if running; then seen=1; refocus || true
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
    environment.systemPackages = [ pkgs.mangohud ubisoftQuiet ];

    # `gamemoderun %command%` in a game's launch options: performance CPU
    # governor, higher priority and the power cap above while it runs.
    programs.gamemode = {
      enable = true;
      settings.general.renice = 10;
      settings.custom = {
        start = "${cap} on";
        end = "${cap} off";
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

    # 16 GB and no swap: big games fill RAM, so compressed swap in RAM keeps
    # them from stuttering or being killed.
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
