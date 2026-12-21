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
    ../../modules/nixos/desktop/remote-play.nix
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

  # System-wide `gta6` launcher (packages/gta6, Rust): a terminal menu that runs
  # the game as a systemd --user unit, logs playtime and backs up the save.
  # Both migueltaibo and pablotaibo play, with separate per-user saves/prefixes
  # (~/.local/share/larp); only migueltaibo's go to Store.
  environment.systemPackages = [
    (pkgs.callPackage ../../packages/gta6 { })
  ];
}
