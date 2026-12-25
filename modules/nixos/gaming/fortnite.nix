# Fortnite launcher, shared Heroic install (/srv/heroic/Fortnite) and Waybar
# icon extractor, layered on top of modules/nixos/gaming/eac.nix.
{ config, lib, pkgs, pkgsUnstable, ... }:
let
  wrapPrime = import ../lib/prime-offload.nix;
  bootOnce = config.dotfiles.eac.bootOnce;

  # Unstable Heroic (>= 2.22.4). Wrapped with PRIME offload on hybrid laptops.
  heroicApp =
    if config.hardware.nvidia.prime.offload.enable then
      wrapPrime { inherit pkgs; pkg = pkgsUnstable.heroic; bin = "heroic"; }
    else
      pkgsUnstable.heroic;

  # Heroic environment variables Fortnite needs (brain: projects/dotfiles/eac-fortnite.md).
  fortniteEnv = [
    { key = "WINE_CPU_TOPOLOGY"; value = "16:0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15"; }
    { key = "VKD3D_CONFIG"; value = "no_descriptor_heap"; }
    { key = "__GL_SHADER_DISK_CACHE"; value = "1"; }
    { key = "__GL_SHADER_DISK_CACHE_SIZE"; value = "10737418240"; }
    { key = "__GL_SHADER_DISK_CACHE_SKIP_CLEANUP"; value = "1"; }
  ];

  # `fortnite [--yes] [--log]`:
  # - On normal boot: asks, marks pending and reboots once into NixOS EAC.
  # - On NixOS EAC: enforces Heroic settings and launches Fortnite cleanly.
  #   Pass `--log` only when benchmarking frame times to ~/games/mangohud-logs.
  fortnite = pkgs.writeShellApplication {
    name = "fortnite";
    runtimeInputs = with pkgs; [
      coreutils
      jq
      procps
      zenity
      systemd
      libnotify
      heroicApp
      config.programs.hyprland.package
    ];
    text = ''
      yes=0
      log=0
      for arg in "$@"; do
        case "$arg" in
          --yes) yes=1 ;;
          --log) log=1 ;;
        esac
      done

      uid=$(id -u)
      pending="''${XDG_STATE_HOME:-$HOME/.local/state}/fortnite-pending"
      games="''${XDG_CONFIG_HOME:-$HOME/.config}/heroic/GamesConfig/Fortnite.json"

      if [ "$(cat /etc/specialisation 2>/dev/null)" = eac ]; then
        rm -f "$pending"
        if [ -f "$games" ] && ! pgrep -u "$uid" -if heroic >/dev/null; then
          tmp=$(mktemp)
          if [ "$log" = 1 ]; then
            logs="$HOME/games/mangohud-logs"
            mkdir -p "$logs"
            mango="alpha=0.0,background_alpha=0.0,autostart_log=1,log_interval=0,output_folder=$logs"
            show_hud=true
          else
            mango=""
            show_hud=false
          fi
          if jq --argjson want ${lib.escapeShellArg (builtins.toJSON fortniteEnv)} \
            --arg mango "$mango" --argjson showHud "$show_hud" '
            (if $mango != "" then $want + [{ key: "MANGOHUD_CONFIG", value: $mango }] else $want end) as $final
            | ($want | map(.key) + ["MANGOHUD_CONFIG"]) as $keys
            | .Fortnite.enviromentOptions =
                ([(.Fortnite.enviromentOptions // [])[] | select(.key as $k | $keys | index($k) | not)] + $final)
            | .Fortnite.wrapperOptions =
                ([(.Fortnite.wrapperOptions // [])[] | select(.exe != "taskset")] + [{ exe: "taskset", args: "-c 0-15" }])
            | .Fortnite.showMangohud = $showHud
            | .Fortnite.useGameMode = true
            | .Fortnite.verboseLogs = false
          ' "$games" > "$tmp"; then mv "$tmp" "$games"; else rm -f "$tmp"; fi
        fi

        store="''${XDG_CONFIG_HOME:-$HOME/.config}/heroic/store/config.json"
        if [ -f "$store" ] && ! pgrep -u "$uid" -if heroic >/dev/null; then
          tmp=$(mktemp)
          if jq '.settings.noTrayIcon = true | .settings.hideWindowOnProtocolLaunch = true' \
            "$store" > "$tmp"; then mv "$tmp" "$store"; else rm -f "$tmp"; fi
        fi

        export PATH="/run/wrappers/bin:/etc/profiles/per-user/$USER/bin:/run/current-system/sw/bin:$PATH"

        game=FortniteClient-Win64-Shipping
        if pgrep -u "$uid" -f "$game" >/dev/null; then
          hyprctl dispatch focuswindow class:steam_app_0 >/dev/null || true
          exit 0
        fi
        heroic "heroic://launch?appName=Fortnite&runner=legendary" >/dev/null 2>&1 &

        for _ in $(seq 180); do
          pgrep -u "$uid" -f "$game" >/dev/null && break
          sleep 1
        done
        if ! pgrep -u "$uid" -f "$game" >/dev/null; then
          notify-send -i fortnite Fortnite "The game didn't start, opening Heroic"
          pkill -u "$uid" -f share/heroic/resources/app.asar || true
          sleep 3
          exec heroic
        fi

        while pgrep -u "$uid" -f "$game" >/dev/null; do sleep 5; done
        pkill -u "$uid" -f share/heroic/resources/app.asar || true
        exit 0
      fi

      if [ "$yes" != 1 ]; then
        question="Fortnite needs NixOS EAC. Reboot into it now? Save your work first."
        if [ -t 0 ]; then
          read -r -p "$question [y/N] " answer
          case "$answer" in y*|Y*|s*|S*) ;; *) exit 0 ;; esac
        else
          zenity --question --title=Fortnite --text="$question" --ok-label=Reboot --cancel-label=Cancel || exit 0
        fi
      fi

      mkdir -p "$(dirname "$pending")"
      touch "$pending"
      if ! /run/wrappers/bin/sudo -n ${bootOnce}/bin/boot-once eac; then
        rm -f "$pending"
        echo "fortnite: couldn't set the one-time boot into NixOS EAC" >&2
        exit 1
      fi
      exec systemctl reboot
    '';
  };

  fortniteDesktop = pkgs.makeDesktopItem {
    name = "fortnite";
    desktopName = "Fortnite";
    comment = "Reboot into NixOS EAC if needed and play Fortnite";
    exec = "fortnite";
    icon = "fortnite";
    categories = [ "Game" ];
  };

  shareUsers = config.dotfiles.steam.users;

  fortniteShare = pkgs.writeShellApplication {
    name = "fortnite-share";
    runtimeInputs = with pkgs; [ coreutils findutils util-linux systemd ];
    text = ''
      [ "$(id -u)" = 0 ] || { echo "fortnite-share: run it with sudo" >&2; exit 1; }
      dst=/srv/heroic/Fortnite
      mkdir -p "$dst"
      chmod 700 /srv/heroic
      if [ -n "$(ls -A "$dst")" ]; then
        echo "fortnite-share: $dst already holds the game"
      else
        for name in ${lib.escapeShellArgs (lib.attrNames shareUsers)}; do
          src=/home/$name/games/heroic/Fortnite
          unit=$(systemd-escape -p --suffix=mount "$src")
          systemctl stop "$unit" 2>/dev/null || true
          if [ -d "$src" ] && [ -n "$(ls -A "$src")" ]; then
            echo "fortnite-share: moving $src to $dst"
            find "$src" -mindepth 1 -maxdepth 1 -exec mv -t "$dst" {} +
            chown -R root:root "$dst"
            break
          fi
        done
      fi
      for name in ${lib.escapeShellArgs (lib.attrNames shareUsers)}; do
        for d in games games/heroic games/heroic/prefixes games/heroic/Fortnite; do
          [ -d "/home/$name/$d" ] || install -d -o "$name" -g users "/home/$name/$d"
        done
        systemctl start "$(systemd-escape -p --suffix=mount "/home/$name/games/heroic/Fortnite")"
      done
      echo "fortnite-share: done; the game is at ~/games/heroic/Fortnite for every account"
    '';
  };

  fortniteIcon = pkgs.writeShellApplication {
    name = "fortnite-icon";
    runtimeInputs = with pkgs; [ coreutils gnugrep gnused jq icoutils procps ];
    text = ''
      installed="''${XDG_CONFIG_HOME:-$HOME/.config}/heroic/legendaryConfig/legendary/installed.json"
      dir=$(jq -r '.Fortnite.install_path // empty' "$installed" 2>/dev/null || true)
      exe="''${dir:-$HOME/games/heroic/Fortnite}/FortniteGame/Binaries/Win64/FortniteLauncher.exe"
      icon="''${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/256x256/apps/fortnite.png"
      [ -f "$exe" ] || exit 0
      [ "$exe" -nt "$icon" ] || exit 0
      name=$(wrestool -l -t 3 "$exe" | sed -n 's/.*--name=\([0-9]*\).*size=\([0-9]*\).*/\2 \1/p' | sort -n | tail -1 | cut -d' ' -f2)
      [ -n "$name" ] || exit 0
      mkdir -p "$(dirname "$icon")"
      tmp=$(mktemp)
      wrestool -x --raw -t 3 -n "$name" "$exe" > "$tmp"
      if [ "$(head -c 4 "$tmp" | tail -c 3)" = PNG ]; then
        mv "$tmp" "$icon"
        uid=$(id -u)
        pkill -u "$uid" -USR2 -x .waybar-wrapped || pkill -u "$uid" -USR2 -x waybar || true
      else
        rm -f "$tmp"
      fi
    '';
  };
in {
  specialisation.eac.configuration = {
    systemd.user.services.fortnite-autostart = {
      description = "Open Fortnite after rebooting into NixOS EAC for it";
      wantedBy = [ "graphical-session.target" ];
      after = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];
      unitConfig.ConditionPathExists = "%h/.local/state/fortnite-pending";
      serviceConfig.ExecStart = "${fortnite}/bin/fortnite";
    };
  };

  environment.systemPackages = [ heroicApp fortnite fortniteDesktop fortniteShare ];

  systemd.user.services.fortnite-icon = {
    description = "Copy Fortnite's icon from the installed game";
    wantedBy = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${fortniteIcon}/bin/fortnite-icon";
    };
  };

  systemd.tmpfiles.rules = [
    "d /srv/heroic 0700 root root -"
    "d /srv/heroic/Fortnite 0755 root root -"
  ] ++ lib.concatMap (name: [
    "d /home/${name}/games/heroic 0755 ${name} users -"
    "d /home/${name}/games/heroic/prefixes 0755 ${name} users -"
  ]) (lib.attrNames shareUsers);

  fileSystems = lib.mapAttrs' (name: uid: lib.nameValuePair "/home/${name}/games/heroic/Fortnite" {
    device = "/srv/heroic/Fortnite";
    fsType = "none";
    options = [ "bind" "X-mount.idmap=u:0:${toString uid}:1 g:0:100:1" "nofail" ];
  }) shareUsers;
}
