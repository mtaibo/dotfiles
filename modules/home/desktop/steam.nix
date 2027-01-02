# Steam with the desktop's glass, palette and font. Its interface is a web page
# without a place for user styles, so a small service adds them each time Steam
# starts (assets/steam). If an update breaks it, Steam just looks like Steam.
{ config, lib, pkgs, ... }:
let
  c = config.lib.stylix.colors;
  bases = lib.genAttrs (map (n: "0${n}") (lib.stringToCharacters "0123456789ABCDEF")) (n: "#${c."base${n}"}");
  # The same glass as Firefox's.
  window = "rgba(${c.base00-rgb-r}, ${c.base00-rgb-g}, ${c.base00-rgb-b}, ${toString config.stylix.opacity.terminal})";
  css = pkgs.writeText "steam.css" ''
    :root {
    ${lib.concatStrings (lib.mapAttrsToList (n: v: "  --p-${n}: ${v};\n") bases)}  --p-window: ${window};
    }
    ${builtins.readFile ../../../assets/steam/theme.css}
  '';
in {
  systemd.user.services.steam-theme = {
    Unit = {
      Description = "Theme for Steam's interface";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
    };
    Service = {
      ExecStart = lib.escapeShellArgs [
        (lib.getExe pkgs.nodejs) "${../../../assets/steam/inject.mjs}" "${../../../assets/steam/theme.js}"
        css bases."0D" config.stylix.fonts.sansSerif.name
      ];
      Restart = "on-failure";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  wayland.windowManager.hyprland.settings.windowrule = [
    "opacity 0.99 override, class:^(steam)$"
    # See-through windows would float, on top of the bar.
    "tile, class:^(steam)$, title:^(Steam|Friends List|Lista de amigos)$"
  ];
}
