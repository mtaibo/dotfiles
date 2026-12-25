# Shared Stylix foundation (polarity, palette, fonts and opacity) used by both
# NixOS workstations (modules/nixos/gui/stylix.nix) and macOS Firefox
# (modules/home/browsers/firefox-darwin.nix).
pkgs: {
  polarity = "dark";
  base16Scheme = import ./palette.nix;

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

  opacity = {
    desktop = 0.6;
    popups = 0.85;
    terminal = 0.7;
  };
}
