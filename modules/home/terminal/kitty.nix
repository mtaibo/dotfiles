# Unified Kitty configuration for Linux (Hyprland + Stylix) and macOS.
# Both platforms share the exact same base16 palette (modules/common/palette.nix),
# top pill tab bar (assets/kitty/tab_bar.py) and VS Code key unmaps (unmap.conf).
{ config, lib, pkgs, ... }:
let
  inherit (pkgs.stdenv.hostPlatform) isDarwin isLinux;
  p = import ../../common/palette.nix;
in {
  programs.kitty = {
    enable = true;

    settings = {
      disable_ligatures = "never";
      window_padding_width = 15;
      confirm_os_window_close = 0;

      # Top pill tab bar (assets/kitty/tab_bar.py): "1  folder  what's running".
      tab_bar_edge = "top";
      tab_bar_style = "custom";
      tab_bar_margin_width = 10;
      tab_bar_margin_height = "10 0";
      active_tab_foreground = lib.mkForce "#ffffff";
      active_tab_background = lib.mkForce "#${p.base02}";
      inactive_tab_foreground = lib.mkForce "#${p.base04}";
    } // lib.optionalAttrs isLinux {
      hide_window_decorations = "yes";
      linux_display_server = "wayland";
    } // lib.optionalAttrs isDarwin {
      # SF Mono with ligatures and Nerd Font icons (hosts/macbook/default.nix).
      font_family = "Liga SFMono Nerd Font";
      font_size = "14.0";
      # Hides the title bar while keeping macOS rounded corners.
      hide_window_decorations = "titlebar-only";
      # macOS can't darken the blur behind the window like Hyprland does, so a
      # slightly higher opacity matches the desktop's frosted glass look.
      background_opacity = "0.8";
      background_blur = 20;

      # Same base16 palette as Linux Stylix (modules/common/palette.nix).
      background = "#${p.base00}";
      foreground = "#${p.base05}";
      selection_background = "#${p.base02}";
      selection_foreground = "#${p.base07}";
      url_color = "#${p.base0D}";
      cursor = "#${p.base05}";
      color0 = "#${p.base00}";
      color8 = "#${p.base03}";
      color1 = "#${p.base08}";
      color9 = "#${p.base08}";
      color2 = "#${p.base0B}";
      color10 = "#${p.base0B}";
      color3 = "#${p.base0A}";
      color11 = "#${p.base0A}";
      color4 = "#${p.base0D}";
      color12 = "#${p.base0D}";
      color5 = "#${p.base0E}";
      color13 = "#${p.base0E}";
      color6 = "#${p.base0C}";
      color14 = "#${p.base0C}";
      color7 = "#${p.base05}";
      color15 = "#${p.base07}";
    };

    keybindings = {
      # Claude Code takes Esc+Enter as a new line, also inside tmux, where kitty's
      # own keyboard protocol doesn't get through.
      "shift+enter" = "send_text all \\x1b\\r";
    } // lib.optionalAttrs isDarwin {
      # Browser-style tab switching on macOS (Ctrl+Tab stays with Neovim).
      "cmd+1" = "goto_tab 1";
      "cmd+2" = "goto_tab 2";
      "cmd+3" = "goto_tab 3";
      "cmd+4" = "goto_tab 4";
      "cmd+5" = "goto_tab 5";
      "cmd+6" = "goto_tab 6";
      "cmd+7" = "goto_tab 7";
      "cmd+8" = "goto_tab 8";
      "cmd+9" = "goto_tab 9";
      "cmd+opt+left" = "previous_tab";
      "cmd+opt+right" = "next_tab";
      "cmd+opt+shift+left" = "move_tab_backward";
      "cmd+opt+shift+right" = "move_tab_forward";
    };

    # On Linux, override Stylix's color8 (base02, nearly invisible against the
    # background) with base03 (muted grey) so eza/ls/starship stay legible.
    extraConfig = lib.mkAfter (
      lib.optionalString isLinux ''
        color8 ${config.lib.stylix.colors.withHashtag.base03}
      ''
      + builtins.readFile ../../../assets/kitty/unmap.conf
    );
  };

  xdg.configFile."kitty/tab_bar.py".source = ../../../assets/kitty/tab_bar.py;

  # Migration from the old Darwin setup that symlinked ~/.config/kitty directly
  # to a read-only /nix/store directory: unlink it before Home Manager creates
  # individual files inside ~/.config/kitty/.
  home.activation.migrateKittyDir = lib.hm.dag.entryBefore [ "checkLinkTargets" ] ''
    if [ -L "$HOME/.config/kitty" ]; then
      $DRY_RUN_CMD rm "$HOME/.config/kitty"
    fi
  '';
}
