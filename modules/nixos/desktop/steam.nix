{ config, lib, pkgs, ... }:
let
  users = config.dotfiles.steam.users;
  names = lib.attrNames users;

  # While a game runs, cores stop at 4.9 GHz instead of 5.3–5.4. The top bins
  # need the most voltage: on the desktop's 13700K they took games to 95+ °C
  # and constant thermal throttling for barely any extra speed. E-cores
  # (4.2 GHz) are below the cap and stay as they are.
  cpuGameCap = pkgs.writeShellApplication {
    name = "cpu-game-cap";
    text = ''
      for p in /sys/devices/system/cpu/cpufreq/policy*; do
        max=$(cat "$p/cpuinfo_max_freq")
        if [ "''${1:-}" = on ] && [ "$max" -gt 4900000 ]; then
          echo 4900000 > "$p/scaling_max_freq"
        else
          echo "$max" > "$p/scaling_max_freq"
        fi
      done
    '';
  };
  cap = "/run/wrappers/bin/sudo -n ${cpuGameCap}/bin/cpu-game-cap";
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
    environment.systemPackages = [ pkgs.mangohud ];

    # `gamemoderun %command%` in a game's launch options: performance CPU
    # governor, higher priority and the frequency cap above while it runs.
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
