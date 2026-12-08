# Same system as the desktop on a laptop. The installer on the USB
# (hosts/installer) writes the files only this machine can know:
# hardware-configuration.nix, windows.nix (where Windows boots from) and,
# when it has an NVIDIA card, gpu.nix.
{ config, lib, pkgs, ... }:
let
  optionalFile = f: lib.optional (builtins.pathExists f) f;
in {
  imports = [ ../../modules/nixos/workstation.nix ../../modules/nixos/eac.nix ./acer-turbo.nix ./performance.nix ./external-monitor.nix ./windows-boot.nix ./headset.nix ]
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

    # The laptop's own panel doesn't light up. Switched off from boot, so the
    # console, the login screen and Hyprland all go to the external monitor
    # instead of drawing on a dark screen. Drop this if the panel gets fixed.
    boot.kernelParams = [ "video=eDP-1:d" ];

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
      };
      dotfiles.english = {
        "Subir el brillo" = "Brightness up";
        "Bajar el brillo" = "Brightness down";
      };
    }];
  };
}
