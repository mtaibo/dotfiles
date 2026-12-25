{ pkgs, inputs, ... }:
let
  walls = import ../../common/wallpapers.nix pkgs;
  base = import ../../common/stylix.nix pkgs;
in {
  imports = [ inputs.stylix.nixosModules.stylix ];

  stylix = base // {
    enable = true;
    image = walls.default;

    cursor = {
      package = pkgs.bibata-cursors;
      name = "Bibata-Modern-Classic";
      size = 24;
    };
  };

  # System/general wallpaper (modules/common/wallpapers.nix): only `walls.owner`
  # can change it (0755), while SDDM and every other account can read it as the
  # login screen and initial default.
  systemd.tmpfiles.rules = [
    "d /var/lib/wallpaper 0755 ${walls.owner} users -"
    "L ${walls.current} - - - - ${walls.default}"
  ];

  # Shared across every user defined in modules/nixos/workstation.nix.
  home-manager.sharedModules = [
    ../../home/browsers/firefox-theme.nix
    {
      stylix.targets = {
        # These apps keep their own hand-picked themes.
        neovim.enable = false;
        # Starship uses named ANSI colours so its accent follows the wallpaper.
        starship.enable = false;
        # Waybar is styled by hand in modules/home/desktop/waybar.nix.
        waybar.enable = false;
      };
    }
  ];
}
