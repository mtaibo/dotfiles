{ ... }: {
  imports = [
    ./hardware-configuration.nix
    ../../modules/nixos/workstation.nix
    ../../modules/nixos/desktop/nvidia.nix
    ../../modules/nixos/desktop/motherboard.nix
    ../../modules/nixos/desktop/headset.nix
    ../../modules/nixos/eac.nix
    ../../modules/nixos/desktop/boot-menu.nix
  ];

  networking.hostName = "desktop";

  # "Fortnite" in the boot menu (brain: projects/dotfiles/fortnite-boot-plan.md).
  dotfiles.eac.menuEntry = true;

  # NTFS "Storage" partition on the Windows dual-boot disk (sda1)
  fileSystems."/mnt/shared" = {
    device = "/dev/disk/by-uuid/342030672030326A";
    fsType = "ntfs3";
    # Group `users` (every account) can write too.
    options = [ "rw" "uid=1000" "gid=100" "umask=002" "nofail" ];
  };
}
