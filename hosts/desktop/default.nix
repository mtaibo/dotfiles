{ ... }: {
  imports = [
    ./hardware-configuration.nix
    ../../modules/nixos/workstation.nix
    ../../modules/nixos/desktop/nvidia.nix
    ../../modules/nixos/desktop/motherboard.nix
    ../../modules/nixos/desktop/headset.nix
    ../../modules/nixos/desktop/eac.nix
  ];

  networking.hostName = "desktop";

  # NTFS "Storage" partition on the Windows dual-boot disk (sda1)
  fileSystems."/mnt/shared" = {
    device = "/dev/disk/by-uuid/342030672030326A";
    fsType = "ntfs3";
    # Group `users` (every account) can write too.
    options = [ "rw" "uid=1000" "gid=100" "umask=002" "nofail" ];
  };
}
