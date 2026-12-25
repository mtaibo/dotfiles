{ config, lib, pkgs, ... }:
let
  c = config.lib.stylix.colors;
  users = map (u: { inherit (u) name; realName = u.description; })
    (lib.filter (u: u.isNormalUser) (lib.attrValues config.users.users));

  design = import ../../common/lockscreen.nix {
    colors = c;
    font = config.stylix.fonts.sansSerif.name;
  };
  styleQml = ''
    import QtQuick

    QtObject {
        readonly property var s: ${builtins.toJSON (design // {
          background = design.background // { color = c.base00; };
          wallpaper = (import ../../common/wallpapers.nix pkgs).current;
          fallbackWallpaper = "${config.stylix.image}";
          inherit users;
          power = {
            size = 44;
            gap = 20;
            bottom = 56;
            glyphFont = config.stylix.fonts.monospace.name;
            glyphSize = 14;
            labelSize = 9;
            hoverFill = "ffffff26";
            hoverOutline = "ffffff4d";
            buttons = [
              # Code points: U+F0425 nf-md-power, U+F0709 nf-md-restart.
              { action = "powerOff"; glyph = 984101; label = "Apagar"; }
              { action = "reboot"; glyph = 984841; label = "Reiniciar"; }
            ];
          };
        })}
    }
  '';
  mainQml = ../../../assets/sddm/Main.qml;

  # Content hash avoids Qt's stale compiled QML cache across store mtimes.
  themeName = "glass-" + builtins.substring 0 8
    (builtins.hashString "sha256" (builtins.readFile mainQml + styleQml));

  theme = pkgs.runCommandLocal "sddm-theme-${themeName}" { } ''
    dir=$out/share/sddm/themes/${themeName}
    mkdir -p $dir
    cp ${mainQml} $dir/Main.qml
    cp ${../../../assets/sddm/metadata.desktop} $dir/metadata.desktop
    cp ${pkgs.writeText "Style.qml" styleQml} $dir/Style.qml
  '';
in {
  services.displayManager = {
    defaultSession = "hyprland";
    sddm = {
      enable = true;
      wayland.enable = true;
      theme = themeName;
      settings.Theme = {
        CursorTheme = config.stylix.cursor.name;
        CursorSize = config.stylix.cursor.size;
      };
    };
  };

  # The greeter's compositor (weston) takes its keymap from here.
  services.xserver.xkb.layout = "es";

  environment.systemPackages = [ theme config.stylix.cursor.package ];
}
