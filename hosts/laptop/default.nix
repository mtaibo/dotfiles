# Same system as the desktop on a laptop. The installer on the USB
# (hosts/installer) writes the files only this machine can know:
# hardware-configuration.nix, windows.nix (where Windows boots from) and,
# when it has an NVIDIA card, gpu.nix.
{ config, lib, pkgs, ... }:
let
  optionalFile = f: lib.optional (builtins.pathExists f) f;
in {
  imports = [ ../../modules/nixos/workstation.nix ]
    ++ optionalFile ./hardware-configuration.nix
    ++ optionalFile ./windows.nix
    ++ optionalFile ./gpu.nix;

  options.dotfiles.windowsEsp = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    description = "Windows' own EFI partition, when it isn't the one NixOS boots from.";
  };

  config = {
    networking.hostName = "laptop";

    hardware.enableRedistributableFirmware = true;
    services.power-profiles-daemon.enable = true;
    services.upower.enable = true;
    environment.systemPackages = [ pkgs.brightnessctl ];

    home-manager.sharedModules = [{
      wayland.windowManager.hyprland.settings = {
        bindd = [
          ", XF86MonBrightnessUp, Subir el brillo, exec, brightnessctl set 5%+"
          ", XF86MonBrightnessDown, Bajar el brillo, exec, brightnessctl set 5%-"
        ];
        input.touchpad.natural_scroll = true;
        # The monitor on the HDMI port shows exactly what the laptop screen does.
        monitor = [ "HDMI-A-1,preferred,auto,1,mirror,eDP-1" ];
      };
      dotfiles.english = {
        "Subir el brillo" = "Brightness up";
        "Bajar el brillo" = "Brightness down";
      };
    }];

    # Windows' EFI partition is usually 100 MB, too small for lanzaboote, so
    # NixOS boots from its own and keeps a copy of Windows' boot manager there
    # (systemd-boot only starts loaders on its own partition). Refreshed on
    # every rebuild, in case a Windows update changed it.
    fileSystems."/mnt/windows-esp" = lib.mkIf (config.dotfiles.windowsEsp != null) {
      device = config.dotfiles.windowsEsp;
      fsType = "vfat";
      options = [ "ro" "nofail" "umask=0077" ];
    };
    system.activationScripts.windowsBootManager = lib.mkIf (config.dotfiles.windowsEsp != null) ''
      if ${pkgs.util-linux}/bin/mountpoint -q /mnt/windows-esp && [ -d /mnt/windows-esp/EFI/Microsoft ]; then
        mkdir -p /boot/EFI
        ${pkgs.rsync}/bin/rsync -a --delete /mnt/windows-esp/EFI/Microsoft/ /boot/EFI/Microsoft/
      fi
    '';
  };
}
