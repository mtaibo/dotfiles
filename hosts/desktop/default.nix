{ pkgs, ... }: {
  imports = [
    ./hardware-configuration.nix
    ../../modules/nixos/workstation.nix
    ../../modules/nixos/desktop/nvidia.nix
    ../../modules/nixos/desktop/motherboard.nix
    ../../modules/nixos/desktop/headset.nix
    ../../modules/nixos/eac.nix
    ../../modules/nixos/desktop/silent-boot.nix
    ../../modules/nixos/desktop/sunshine.nix
    # The rEFInd menu (NixOS, Fortnite, Windows 11) is off since Windows was
    # removed (2026-12-11): the desktop boots straight into NixOS and
    # `fortnite` reboots into NixOS EAC on its own. Kept to turn back on.
    # ../../modules/nixos/desktop/boot-menu.nix
  ];

  networking.hostName = "desktop";

  # No Windows on this host any more.
  dotfiles.boot.windows = false;

  # "Fortnite" in the boot menu (brain: projects/dotfiles/fortnite-boot-plan.md).
  # Off with the menu; `fortnite` still boots into NixOS EAC.
  # dotfiles.eac.menuEntry = true;

  # ext4 "Storage" partition on the second SSD (SanDisk SSD PLUS 480 GB)
  fileSystems."/mnt/shared" = {
    device = "/dev/disk/by-label/Storage";
    fsType = "ext4";
    options = [ "defaults" "noatime" "nofail" ];
  };

  # Keep /mnt/shared group-writable (setgid `users`) so both accounts can write.
  systemd.tmpfiles.rules = [
    "d /mnt/shared 2775 migueltaibo users -"
  ];

  # Expose /mnt/shared at ~/shared for migueltaibo.
  home-manager.users.migueltaibo = { config, ... }: {
    home.file."shared".source = config.lib.file.mkOutOfStoreSymlink "/mnt/shared";
  };

  # System-wide `gta6` launcher so both migueltaibo and pablotaibo can play
  # with separate per-user saves/prefixes (~/.local/share/larp).
  environment.systemPackages = [
    (pkgs.writeShellScriptBin "gta6" ''
      set -euo pipefail

      # Prefer NVMe copy (~/gta6), fall back to shared SATA SSD (/mnt/shared/gta6).
      GAME_EXE=""
      for base in "$HOME/gta6" "$HOME/shared/gta6" "/mnt/shared/gta6"; do
        if [[ -f "$base/game-installation/game_scarlett_master.exe" ]]; then
          GAME_EXE="$base/game-installation/game_scarlett_master.exe"
          break
        fi
      done
      if [[ -z "$GAME_EXE" ]]; then
        echo "gta6: game_scarlett_master.exe not found in ~/gta6 or /mnt/shared/gta6" >&2
        exit 1
      fi

      LARP_APP=""
      for base in "$HOME/gta6" "$HOME/shared/gta6" "/mnt/shared/gta6"; do
        if [[ -x "$base/larp-launcher/larp-app/linux/run.sh" ]]; then
          LARP_APP="$base/larp-launcher/larp-app"
          break
        fi
      done
      if [[ -z "$LARP_APP" ]]; then
        echo "gta6: larp run.sh not found in ~/gta6 or /mnt/shared/gta6" >&2
        exit 1
      fi

      # Ensure shared Steam Proton Experimental is found even if Steam hasn't run yet.
      if [[ -z "''${PROTONPATH:-}" && -d "$HOME/games/steam/SteamLibrary/steamapps/common/Proton - Experimental" ]]; then
        export PROTONPATH="$HOME/games/steam/SteamLibrary/steamapps/common/Proton - Experimental"
      fi

      export LARP_GAME_EXE="$GAME_EXE"
      export LARP_LINUX_GPU="''${LARP_LINUX_GPU:-nvidia}"
      export VKD3D_CONFIG="''${VKD3D_CONFIG:-pipeline_library_app_cache,no_descriptor_heap}"
      export VKD3D_DISABLE_EXTENSIONS="''${VKD3D_DISABLE_EXTENSIONS:-VK_NV_raw_access_chains}"
      export LARP_TITLE_TEXTURES_IN_HEAPS="''${LARP_TITLE_TEXTURES_IN_HEAPS:-1}"
      export LARP_FRAME_RATE="''${LARP_FRAME_RATE:-60}"
      export LARP_REFLEX="''${LARP_REFLEX:-boost}"
      export LARP_DISPLAY_MODE="''${LARP_DISPLAY_MODE:-borderless}"
      export LARP_PROMPTS="''${LARP_PROMPTS:-auto}"
      export UMU_RUNTIME_UPDATE="''${UMU_RUNTIME_UPDATE:-0}"

      # Keep umu-shim inside steamrt4 (umu-launcher 1.3.0 expects it there).
      if [[ -d "$HOME/.local/share/umu/steamrt4" && ! -x "$HOME/.local/share/umu/steamrt4/umu-shim" && -x "$HOME/.local/share/umu/umu-shim" ]]; then
        cp "$HOME/.local/share/umu/umu-shim" "$HOME/.local/share/umu/steamrt4/umu-shim"
      fi

      # Initialize per-user Proton prefix automatically on first run.
      if [[ ! -f "$HOME/.local/share/larp/pfx/system.reg" ]]; then
        "$LARP_APP/linux/setup.sh" --skip-d3dcompiler
      fi

      # Always pin DLSS 310.9.16 from larp (driver's 310.2.1 nvngx_dlssg.dll fails with InvalidParameter).
      DLSS_DIR="$HOME/.local/share/larp/dlss"
      mkdir -p "$DLSS_DIR"
      for dll in nvngx_dlss.dll nvngx_dlssd.dll nvngx_dlssg.dll; do
        if [[ -f "$LARP_APP/bin/dlss/$dll" ]]; then
          ln -sf "$LARP_APP/bin/dlss/$dll" "$DLSS_DIR/$dll"
        fi
      done

      RUN_SH="$LARP_APP/linux/run.sh"
      case "''${1:-}" in
        --zip-logs|--print-env|--dry-run|--help|-h)
          exec "$RUN_SH" "$@"
          ;;
        --)
          exec gamemoderun "$RUN_SH" "$@"
          ;;
        "")
          exec gamemoderun "$RUN_SH" -- --console series-s
          ;;
        *)
          exec gamemoderun "$RUN_SH" -- --console series-s "$@"
          ;;
      esac
    '')
  ];
}
