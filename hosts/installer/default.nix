# USB installer for the laptop: `nix build .#installer`, write the ISO to a
# USB stick, boot from it and run `instalar-laptop`.
{ lib, pkgs, modulesPath, inputs, ... }:
let
  instalar-laptop = pkgs.writeShellApplication {
    name = "instalar-laptop";
    runtimeInputs = with pkgs; [
      coreutils util-linux gptfdisk parted dosfstools e2fsprogs pciutils
      gnugrep gawk gnused rsync git sbctl nixos-install-tools iputils
    ];
    text = builtins.readFile ./instalar-laptop.sh;
  };
in {
  imports = [ "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix" ];

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nixpkgs.config.allowUnfree = true;
  hardware.enableRedistributableFirmware = true;

  # Wi-Fi with nmtui instead of wpa_supplicant by hand.
  networking.wireless.enable = lib.mkForce false;
  networking.networkmanager.enable = true;

  console.keyMap = "es";
  time.timeZone = "Europe/Madrid";

  # The dotfiles go inside the ISO, with the script that installs them.
  environment.etc.dotfiles.source = inputs.self;
  environment.systemPackages = [ instalar-laptop pkgs.git ];

  services.getty.helpLine = lib.mkForce ''

    Instalar NixOS en este portátil, junto a Windows:
      1. Wi-Fi:  nmtui
      2.         sudo instalar-laptop
  '';
}
