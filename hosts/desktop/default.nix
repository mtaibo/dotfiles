{ pkgs, ... }: {
  imports = [
    ./hardware-configuration.nix
    ../../modules/nixos/workstation.nix
    ../../modules/nixos/nvidia.nix
    ../../modules/nixos/silent-boot.nix
    ../../modules/nixos/gaming/eac.nix
    ../../modules/nixos/gaming/fortnite.nix
    ./audio.nix
    ./chrome.nix
    ./cooling.nix
    ./rgb.nix
    ./remote-play.nix
    ./machines.nix
  ];

  networking.hostName = "desktop";

  # ext4 "Storage" partition on the second SSD (SanDisk SSD PLUS 480 GB).
  fileSystems."/mnt/shared" = {
    device = "/dev/disk/by-label/Storage";
    fsType = "ext4";
    options = [ "defaults" "noatime" "nofail" ];
  };

  # Keep /mnt/shared group-writable (setgid `users`) so both accounts can write.
  systemd.tmpfiles.rules = [
    "d /mnt/shared 2775 migueltaibo users -"
  ];

  # Desktop-only Home Manager configs: ~/shared + Assetto Corsa presets for
  # migueltaibo, the RTX 4070 120 Hz MangoHud preset and `desktop` for both accounts.
  home-manager.sharedModules = [
    ../../modules/home/desktop/mangohud.nix
    ../../tools/desktop
    # Reloading Hyprland's config (every `update` does) turns the monitor, keyboard
    # and mouse back on: off again if the remote mode is on.
    { wayland.windowManager.hyprland.settings.exec = [ "systemctl --user try-restart remote-play-session.service" ]; }
  ];
  home-manager.users.migueltaibo = { config, ... }: {
    imports = [
      ../../modules/home/blender.nix
      ../../modules/home/desktop/assetto-corsa.nix
      ../../tools/mac
      ../../tools/dot-bridge
    ];
    home.file."shared".source = config.lib.file.mkOutOfStoreSymlink "/mnt/shared";
  };

  # System-wide `gta6` launcher (tools/gta6, Rust).
  environment.systemPackages = [
    (pkgs.callPackage ../../tools/gta6/package.nix { })
  ];
}
