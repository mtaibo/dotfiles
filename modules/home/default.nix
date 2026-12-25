# Workstation Home Manager profile (macbook, desktop, laptop): adds the unified
# Kitty terminal, unified Firefox browser and Linux XDG layout on top of base.nix.
{ pkgs, lib, ... }: {
  imports = [
    ./base.nix
    ./terminal/kitty.nix
    ./browsers/firefox.nix
  ];

  xdg.userDirs = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    enable = true;
    createDirectories = true;
    desktop = "$HOME/downloads";
    documents = "$HOME/downloads";
    download = "$HOME/downloads";
    music = "$HOME/downloads";
    pictures = "$HOME/downloads";
    publicShare = "$HOME/downloads";
    templates = "$HOME/downloads";
    videos = "$HOME/downloads";
  };
}
