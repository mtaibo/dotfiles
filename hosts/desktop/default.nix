{ ... }: {
  imports = [
    ./hardware-configuration.nix
    ../../modules/nixos/workstation.nix
    ../../modules/nixos/desktop/nvidia.nix
    ../../modules/nixos/desktop/motherboard.nix
    ../../modules/nixos/desktop/headset.nix
    ../../modules/nixos/eac.nix
    ../../modules/nixos/desktop/silent-boot.nix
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

  # NTFS "Storage" partition on the second SSD (sda1)
  fileSystems."/mnt/shared" = {
    device = "/dev/disk/by-uuid/342030672030326A";
    fsType = "ntfs3";
    # Group `users` (every account) can write too.
    options = [ "rw" "uid=1000" "gid=100" "umask=002" "nofail" ];
  };
}
