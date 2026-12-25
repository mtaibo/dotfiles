# Acer Predator Helios 300 (PH315-54) running the shared NixOS workstation.
# The USB installer (hosts/installer) generates hardware-configuration.nix,
# windows.nix and gpu.nix for this machine.
{ lib, pkgs, ... }:
let
  optionalFile = f: lib.optional (builtins.pathExists f) f;
in {
  imports = [
    ../../modules/nixos/workstation.nix
    ../../modules/nixos/gaming/eac.nix
    ../../modules/nixos/gaming/fortnite.nix
    ./acer.nix
    ./gpu-tuning.nix
    ./display.nix
    ./windows-boot.nix
    ./audio.nix
  ]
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

    # Internal panel doesn't light up; disable at kernel level so console, SDDM
    # and Hyprland go straight to the external monitor. Drop if repaired.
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
