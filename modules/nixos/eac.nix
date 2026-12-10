# Easy Anti-Cheat Linux v2 boot path (for Fortnite via Proton) and launcher.
#
# Standard NixOS + lanzaboote builds kernels and NVIDIA modules locally and
# signs them with our own sbctl keys, which Epic's EAC Linux v2 rejects.
# eacnix adds a separate `eac` specialisation and UEFI boot entry ("NixOS EAC")
# that boots our NixOS userspace on Bazzite's Universal Blue-signed kernel and
# signed open NVIDIA modules through Fedora's Microsoft-signed shim and GRUB,
# leaving our normal Lanzaboote and Windows 11 entries untouched.
#
# Shared by desktop and laptop. Locally built kernel modules (the desktop's
# it87, the laptop's acer-wmi) are unsigned, so eacnix leaves them out of the
# eac boot; host-specific fallbacks live next to those modules.
#
# Needs Secure Boot on in the firmware (with Microsoft's keys enrolled next to
# ours), TPM 2.0 and VT-d.
#
# First-time MOK enrollment (once):
#   sudo eacnix-enroll-mok
#   sudo eac-reboot          # confirm "Enroll MOK" in MokManager
#   sudo eacnix-check        # verify every EAC v2 requirement on the eac boot
#
# Then, to play: `fortnite` (or "Fortnite" in the launcher) from either boot.
{ config, lib, pkgs, inputs, ... }:
let
  # From unstable: >= 2.22.4 (25.11 ships 2.20.1).
  heroic = inputs.nixpkgs-unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system}.heroic;

  # NixOS 25.11's nvidia-x11 builder still tries to compile the proprietary
  # kernel module (requiring kernel.dev / kernel.moduleBuildDependencies),
  # which Bazzite's binary vendor kernel does not have. With open = true,
  # NixOS only loads passthru.open (Universal Blue's signed modules), so skip
  # the unused kernel build while keeping native 25.11 userspace and firmware.
  eacnixPkgs = import "${inputs.eacnix}/pkgs" { inherit pkgs; };
  bazziteNvidia = eacnixPkgs.bazzite-nvidia.overrideAttrs (old: {
    kernel = null;
    makeFlags = [ ];
    disallowedReferences = [ ];
    nativeBuildInputs = with pkgs; [ perl nukeReferences which libarchive jq ];
    dontBuild = true;
    preInstall = lib.optionalString ((old.preInstall or null) != null) old.preInstall + "\nmkdir -p kernel\n";
    # 25.11's builder only copies firmware/gsp*.bin; 615.x also needs ucodes_*.bin.
    postInstall = lib.optionalString ((old.postInstall or null) != null) old.postInstall + ''
      if [ -n "$firmware" ]; then
        install -Dm644 -t "$firmware/lib/firmware/nvidia/$version" firmware/*.bin
      fi
    '';
  });

  heroicApp = if config.hardware.nvidia.prime.offload.enable then
    pkgs.symlinkJoin {
      name = "heroic-nvidia-${heroic.version}";
      paths = [ heroic ];
      nativeBuildInputs = [ pkgs.makeWrapper ];
      postBuild = ''
        wrapProgram $out/bin/heroic \
          --set __NV_PRIME_RENDER_OFFLOAD 1 \
          --set __NV_PRIME_RENDER_OFFLOAD_PROVIDER NVIDIA-G0 \
          --set __GLX_VENDOR_LIBRARY_NAME nvidia \
          --set __VK_LAYER_NV_optimus NVIDIA_only
      '';
    }
  else heroic;

  # Sets BootNext (the next boot only) to the "NixOS EAC" entry.
  # Passwordless through sudo, so `fortnite` can use it.
  bootOnce = pkgs.writeShellApplication {
    name = "boot-once";
    runtimeInputs = [ config.system.build.eacnix.eacnix-boot ];
    text = ''
      case "''${1:-}" in
        eac) exec eacnix-boot next --label ${lib.escapeShellArg config.eacnix.boot.label} ;;
        *) echo "usage: boot-once eac" >&2; exit 2 ;;
      esac
    '';
  };

  # Heroic environment variables Fortnite needs (brain: projects/dotfiles/
  # eac-fortnite.md). VKD3D_CONFIG avoids the NVRM Xid 13 GPU crash of
  # vkd3d-proton's descriptor heap with Lumen; the rest keeps a 10 GiB NVIDIA
  # shader cache so the first minutes of a match don't stutter.
  # WINE_CPU_TOPOLOGY shows the game only CPUs 0-15 (the desktop's P-cores;
  # all of the laptop's): Unreal gives every new thread an affinity mask of
  # all the CPUs Wine reports, which undid the taskset wrapper and let
  # RenderThread and RHIThread drift to the E-cores.
  fortniteEnv = [
    { key = "WINE_CPU_TOPOLOGY"; value = "16:0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15"; }
    { key = "VKD3D_CONFIG"; value = "no_descriptor_heap"; }
    { key = "__GL_SHADER_DISK_CACHE"; value = "1"; }
    { key = "__GL_SHADER_DISK_CACHE_SIZE"; value = "10737418240"; }
    { key = "__GL_SHADER_DISK_CACHE_SKIP_CLEANUP"; value = "1"; }
  ];

  # One way to play: `fortnite` (or "Fortnite" in the app launcher).
  # - On the normal boot: asks, leaves a mark and reboots once into NixOS EAC,
  #   where fortnite-autostart below opens the game after logging in.
  # - On NixOS EAC: makes sure Fortnite's Heroic settings carry fortniteEnv
  #   and launches it through Heroic.
  # Rebooting from NixOS EAC goes back to the normal boot by itself.
  fortnite = pkgs.writeShellApplication {
    name = "fortnite";
    runtimeInputs = with pkgs; [ coreutils jq procps zenity systemd libnotify heroicApp ];
    text = ''
      pending="''${XDG_STATE_HOME:-$HOME/.local/state}/fortnite-pending"
      games="''${XDG_CONFIG_HOME:-$HOME/.config}/heroic/GamesConfig/Fortnite.json"

      if [ "$(cat /etc/specialisation 2>/dev/null)" = eac ]; then
        rm -f "$pending"
        # Heroic keeps its settings in memory and writes them back: only
        # touch the file while it is closed.
        # - taskset: gamemode pins only the threads alive at launch to the
        #   P-cores (0-15); RenderThread and RHIThread start later and
        #   drifted to the E-cores, which caused the frame drops.
        # - MangoHud logs every frame time to ~/games/mangohud-logs to
        #   measure average and 1 % low FPS. The HUD is drawn fully
        #   transparent: with no_display, MangoHud 0.8.2 doesn't log at all.
        # - GameMode on for every account: on the laptop its start/end hooks
        #   switch Acer's performance profile, which lifts the GPU past 80 W;
        #   a second account's Heroic starts with it off. Verbose logs off.
        logs="$HOME/games/mangohud-logs"
        mkdir -p "$logs"
        if [ -f "$games" ] && ! pgrep -if heroic >/dev/null; then
          tmp=$(mktemp)
          if jq --argjson want ${lib.escapeShellArg (builtins.toJSON fortniteEnv)} \
            --arg mango "alpha=0.0,background_alpha=0.0,autostart_log=1,log_interval=0,output_folder=$logs" '
            ($want + [{ key: "MANGOHUD_CONFIG", value: $mango }]) as $want
            | ($want | map(.key)) as $keys
            | .Fortnite.enviromentOptions =
                ([(.Fortnite.enviromentOptions // [])[] | select(.key as $k | $keys | index($k) | not)] + $want)
            | .Fortnite.wrapperOptions =
                ([(.Fortnite.wrapperOptions // [])[] | select(.exe != "taskset")] + [{ exe: "taskset", args: "-c 0-15" }])
            | .Fortnite.showMangohud = true
            | .Fortnite.useGameMode = true
            | .Fortnite.verboseLogs = false
          ' "$games" > "$tmp"; then mv "$tmp" "$games"; else rm -f "$tmp"; fi
        fi
        # Heroic stays out of sight: no tray icon, no window when a heroic://
        # link launches a game.
        store="''${XDG_CONFIG_HOME:-$HOME/.config}/heroic/store/config.json"
        if [ -f "$store" ] && ! pgrep -if heroic >/dev/null; then
          tmp=$(mktemp)
          if jq '.settings.noTrayIcon = true | .settings.hideWindowOnProtocolLaunch = true' \
            "$store" > "$tmp"; then mv "$tmp" "$store"; else rm -f "$tmp"; fi
        fi
        # Started by fortnite-autostart, PATH is only systemd's minimal one,
        # and Heroic looks up host tools (gamemoderun, mangohud...) on it.
        export PATH="/run/wrappers/bin:/etc/profiles/per-user/$USER/bin:/run/current-system/sw/bin:$PATH"

        game=FortniteClient-Win64-Shipping
        if pgrep -f "$game" >/dev/null; then
          hyprctl dispatch focuswindow class:steam_app_0 >/dev/null || true
          exit 0
        fi
        heroic "heroic://launch?appName=Fortnite&runner=legendary" >/dev/null 2>&1 &

        # If the game hasn't started after 3 minutes, Heroic is waiting on
        # something only its window shows (an update, signing in...): open
        # it normally, and leave it to the player.
        for _ in $(seq 180); do
          pgrep -f "$game" >/dev/null && break
          sleep 1
        done
        if ! pgrep -f "$game" >/dev/null; then
          notify-send -i fortnite Fortnite "The game didn't start, opening Heroic"
          pkill -f share/heroic/resources/app.asar || true
          sleep 3
          exec heroic
        fi

        # Once the game closes, quit the hidden Heroic too.
        while pgrep -f "$game" >/dev/null; do sleep 5; done
        pkill -f share/heroic/resources/app.asar || true
        exit 0
      fi

      if [ "''${1:-}" != --yes ]; then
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

  # Accounts that share the Fortnite install: the ones sharing the Steam
  # library (steam.nix), name to UID.
  shareUsers = config.dotfiles.steam.users;

  # Once per machine, as root (`sudo fortnite-share`): moves an install made
  # before the shared one (an account's own ~/games/heroic/Fortnite) into
  # /srv/heroic/Fortnite and mounts it for every account. A move, not a copy,
  # when /home and /srv are on the same filesystem. Safe to run again.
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
          # The shared (still empty) mount would hide the old files.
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

  # Icon "fortnite" (launcher, notifications and the Waybar island in
  # waybar.nix): the game's own icon, the largest one inside the installed
  # FortniteLauncher.exe, copied to the user's hicolor theme. It isn't kept
  # in the repo; it's taken from the install, again after game updates.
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
      # The biggest icon resource is the 256 px PNG.
      name=$(wrestool -l -t 3 "$exe" | sed -n 's/.*--name=\([0-9]*\).*size=\([0-9]*\).*/\2 \1/p' | sort -n | tail -1 | cut -d' ' -f2)
      [ -n "$name" ] || exit 0
      mkdir -p "$(dirname "$icon")"
      tmp=$(mktemp)
      wrestool -x --raw -t 3 -n "$name" "$exe" > "$tmp"
      if [ "$(head -c 4 "$tmp" | tail -c 3)" = PNG ]; then
        mv "$tmp" "$icon"
        pkill -USR2 -x .waybar-wrapped || pkill -USR2 -x waybar || true
      else
        rm -f "$tmp"
      fi
    '';
  };
in {
  imports = [ inputs.eacnix.nixosModules.default ];

  # A "Fortnite" entry in the boot menu that starts the eac path (shim ->
  # grub -> Bazzite's kernel). Plan and its status: brain
  # projects/dotfiles/fortnite-boot-plan.md. Started from systemd-boot, the
  # menu sits in PCR 4 before shim, so eacnix-check flags measured-chain;
  # whether EAC itself accepts it is what this entry tests (phase 0).
  options.dotfiles.eac.menuEntry = lib.mkEnableOption "a Fortnite entry in the boot menu";

  config = {
    nixpkgs.config.nvidia.acceptLicense = true;

    eacnix = {
      enable = true;
      vendor = "bazzite";
      # Only where NixOS installs NVIDIA's driver (the laptop's gpu.nix is optional).
      nvidia.enable = lib.elem "nvidia" config.services.xserver.videoDrivers;
      boot.addToBootOrder = true;
      # Straight in from the boot menu's "Fortnite", without grub's menu.
      boot.timeout = 0;
    };

    specialisation.eac.configuration = {
      hardware.nvidia.package = lib.mkIf config.eacnix.nvidia.enable (lib.mkOverride 40 bazziteNvidia);
      # EAC Linux v2 checks for `sysctl.kernel.kexec_load_disabled=1` on the
      # measured kernel cmdline at boot (not only via runtime sysctl).
      boot.kernelParams = [ "sysctl.kernel.kexec_load_disabled=1" ]
        # If this boot fails, reboot by itself instead of stopping at a shell:
        # BootNext was one-shot, so the next boot is the normal boot menu.
        # panic_on_fail turns a stage 1 (initrd) failure into a kernel panic,
        # and panic=10 reboots 10 s after any panic.
        ++ [ "boot.panic_on_fail" "panic=10" ];
      # A failing unit doesn't drop into emergency mode; the boot carries on.
      systemd.enableEmergencyMode = false;

      # Tells `fortnite` and the shell's `update` which boot this is (`update`
      # passes `--specialisation eac` so a rebuild here doesn't switch to the
      # normal system's NVIDIA driver under Bazzite's kernel).
      environment.etc.specialisation.text = "eac";

      # After `fortnite` rebooted here, open the game once logged in.
      systemd.user.services.fortnite-autostart = {
        description = "Open Fortnite after rebooting into NixOS EAC for it";
        wantedBy = [ "graphical-session.target" ];
        after = [ "graphical-session.target" ];
        partOf = [ "graphical-session.target" ];
        unitConfig.ConditionPathExists = "%h/.local/state/fortnite-pending";
        serviceConfig.ExecStart = "${fortnite}/bin/fortnite";
      };
    };

    security.sudo.extraRules = [{
      groups = [ "wheel" ];
      commands = [{
        command = "${bootOnce}/bin/boot-once";
        options = [ "NOPASSWD" ];
      }];
    }];

    # Heroic Games Launcher for Epic Games / Fortnite via Proton, plus AppImage
    # support in case Epic's official Linux Launcher preview AppImage is used.
    #
    # EAC Linux v2 inside UMU's Steam Runtime container (pressure-vessel) needs
    # `flatpak-session-helper` (from services.flatpak) or a running Steam client
    # to run its host service installer, and a Polkit auth agent (hyprpolkitagent)
    # so `pkexec` can prompt for root privileges on Hyprland.
    # With PRIME offload (laptop) everything runs on the Intel GPU unless asked:
    # Heroic, and the games it starts, always run on the NVIDIA card.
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

    # Started straight from systemd-boot, the eac path fails EAC ("This
    # game only recognizes the Secure Boot keys of supported Linux
    # distributions", tested 2026-12-06): systemd-boot ends up in PCR 4.
    # So "Fortnite" starts the EDK2 UEFI shell (signed with our sbctl db key,
    # like the laptop's Windows entry), whose startup.nsh sets BootNext to
    # "NixOS EAC" and resets: the board then boots shim -> grub on its own.
    # BootNext is the entry's number as a little-endian UINT16 (Boot0001 ->
    # 0100). sort-key "play-fortnite" sorts after lanzaboote's "lanza" and
    # before "windows".
    system.activationScripts.fortniteBootEntry = lib.mkIf config.dotfiles.eac.menuEntry (lib.stringAfter [ "specialfs" ] ''
      # During boot, activation runs before /boot is mounted.
      if [ -d /sys/firmware/efi/efivars ] && ${pkgs.util-linux}/bin/mountpoint -q /boot; then (
        PATH=${lib.makeBinPath (with pkgs; [ coreutils gnused efibootmgr sbsigntool ])}
        label=${lib.escapeShellArg config.eacnix.boot.label}
        dir=/boot/EFI/fortnite
        entry=/boot/loader/entries/fortnite.conf
        num=$(efibootmgr 2>/dev/null | sed -n "s/^Boot\([0-9A-Fa-f]\{4\}\)\*\{0,1\} $label\(\t\| \{2\}\|\$\).*/\1/p" | head -n1)
        if [ -z "$num" ]; then
          echo "fortnite: no '$label' firmware entry yet; no Fortnite boot entry" >&2
          rm -f "$entry"
          exit 0
        fi
        mkdir -p "$dir" /boot/loader/entries
        if [ -f /var/lib/sbctl/keys/db/db.key ]; then
          sbsign --key /var/lib/sbctl/keys/db/db.key --cert /var/lib/sbctl/keys/db/db.pem \
            --output "$dir/shell.efi.tmp" ${pkgs.edk2-uefi-shell}/shell.efi >/dev/null
          mv "$dir/shell.efi.tmp" "$dir/shell.efi"
        else
          cp ${pkgs.edk2-uefi-shell}/shell.efi "$dir/shell.efi"
        fi
        printf '%s\n' \
          '@echo -off' \
          "setvar BootNext -guid 8BE4DF61-93CA-11D2-AA0D-00E098032B8C -bs -rt -nv =''${num:2:2}''${num:0:2}" \
          'reset' > "$dir/startup.nsh"
        cp ${pkgs.writeText "fortnite.conf" ''
          title Fortnite
          sort-key play-fortnite
          efi /EFI/fortnite/shell.efi
          options -nointerrupt -nomap -noversion -delay 0
        ''} "$entry"
      ) fi
    '');

    services.flatpak.enable = true;
    systemd.packages = [ pkgs.hyprpolkitagent ];
    systemd.user.services.hyprpolkitagent.wantedBy = [ "graphical-session.target" ];

    # EAC's Linux v2 setup detects `/usr` as writable on NixOS and writes its
    # systemd units and `sockets.target.d` drop-in into `/usr/lib/systemd/system`,
    # which neither exists nor is searched by NixOS's systemd. Create it and
    # mirror its units into `/run/systemd/generator` on boot and `daemon-reload`.
    systemd.tmpfiles.rules = [
      "d /usr/lib/systemd/system 0755 root root -"
      "d /usr/libexec 0755 root root -"
      # The shared Fortnite install (below).
      "d /srv/heroic 0700 root root -"
      "d /srv/heroic/Fortnite 0755 root root -"
    ] ++ lib.concatMap (name: [
      # ~/games itself comes from steam.nix.
      "d /home/${name}/games/heroic 0755 ${name} users -"
      "d /home/${name}/games/heroic/prefixes 0755 ${name} users -"
    ]) (lib.attrNames shareUsers);

    # One Fortnite install for every account, like the Steam library
    # (steam.nix): the files live once in /srv/heroic/Fortnite and each
    # account sees them at ~/games/heroic/Fortnite through an idmapped bind
    # mount, owned by itself, so either one's Heroic can update the game.
    # Epic login, Heroic settings and the Wine prefix
    # (~/games/heroic/prefixes/Fortnite) stay per account: the second account
    # imports the game in Heroic from ~/games/heroic/Fortnite.
    fileSystems = lib.mapAttrs' (name: uid: lib.nameValuePair "/home/${name}/games/heroic/Fortnite" {
      device = "/srv/heroic/Fortnite";
      fsType = "none";
      options = [ "bind" "X-mount.idmap=u:0:${toString uid}:1 g:0:100:1" "nofail" ];
    }) shareUsers;
    systemd.generators.usr-lib-systemd-units = pkgs.writeShellScript "usr-lib-systemd-units" ''
      set -eu
      src=/usr/lib/systemd/system
      dst="$1"
      [ -d "$src" ] || exit 0
      for item in "$src"/*; do
        [ -e "$item" ] || continue
        name=$(${pkgs.coreutils}/bin/basename "$item")
        if [ -d "$item" ]; then
          ${pkgs.coreutils}/bin/mkdir -p "$dst/$name"
          for sub in "$item"/*; do
            [ -e "$sub" ] || continue
            ${pkgs.coreutils}/bin/ln -sfn "$sub" "$dst/$name/$(${pkgs.coreutils}/bin/basename "$sub")"
          done
        else
          ${pkgs.coreutils}/bin/ln -sfn "$item" "$dst/$name"
        fi
      done
    '';

    programs.appimage = {
      enable = true;
      binfmt = true;
    };
  };
}
