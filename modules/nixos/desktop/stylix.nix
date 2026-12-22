{ config, lib, pkgs, inputs, ... }:
let
  walls = import ../../wallpapers.nix pkgs;
in {
  imports = [ inputs.stylix.nixosModules.stylix ];

  stylix = {
    enable = true;
    polarity = "dark";
    image = walls.default;

    base16Scheme = import ../../palette.nix;

    fonts = {
      sansSerif = {
        package = pkgs.inter;
        name = "Inter";
      };
      serif = {
        package = pkgs.inter;
        name = "Inter";
      };
      monospace = {
        package = pkgs.nerd-fonts.fira-code;
        name = "FiraCode Nerd Font Mono";
      };
      sizes = {
        applications = 11;
        desktop = 11;
        popups = 11;
        terminal = 15;
      };
    };

    cursor = {
      package = pkgs.bibata-cursors;
      name = "Bibata-Modern-Classic";
      size = 24;
    };

    opacity = {
      desktop = 0.6;
      popups = 0.85;
      terminal = 0.7;
    };
  };

  # System/general wallpaper (see modules/wallpapers.nix): only `walls.owner`
  # can change it (0755), while SDDM and every other account can read it as the
  # login screen and initial default. Other accounts keep their own link under
  # $XDG_STATE_HOME. `L` only creates the link when missing, so the choice
  # survives rebuilds.
  systemd.tmpfiles.rules = [
    "d /var/lib/wallpaper 0755 ${walls.owner} users -"
    "L ${walls.current} - - - - ${walls.default}"
  ];

  # For every user (see hosts/desktop/default.nix).
  home-manager.sharedModules = [
    ../../home/browsers/firefox-theme.nix
    { stylix.targets = {
      # These apps keep their own hand-picked themes.
      neovim.enable = false;
      # The prompt uses the terminal's named colours instead, so its accent
      # follows the wallpaper with kitty's (see modules/home/desktop/wallpaper.nix).
      starship.enable = false;
      vscode.enable = false;
      # The bar is styled by hand in modules/home/desktop/waybar.nix.
      waybar.enable = false;
    }; }
  ];
}
