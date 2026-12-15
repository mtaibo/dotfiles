{ config, ... }: {
  # MangoHud reads ~/.config/MangoHud/wine-<exe>.conf by itself for a Proton
  # game launched with `mangohud`, so no MANGOHUD_CONFIGFILE is needed.
  programs.mangohud = {
    enable = true;
    settingsPerApplication = {
      # Horizon Forbidden West: DLSS Frame Generation locked at 120 (60 real)
      # with `refresh-rate 120` (steam.nix). No MangoHud FPS limit: it fought
      # frame generation. The game greys out its own VSync with FG on, so
      # FIFO is forced here (vsync=3), like NVIDIA's control panel VSync with
      # G-SYNC on Windows; it only applies after restarting the game. The HUD
      # is transparent because MangoHud 0.8.2 doesn't log with no_display.
      # Shift_L+F1 cycles 0/120/60 if a limit is ever wanted. In the game:
      # DLSS Quality, Frame Generation, Reflex on, textures High,
      # anisotropic 16x (brain: projects/dotfiles/horizon-forbidden-west.md).
      wine-HorizonForbiddenWest = {
        alpha = "0.0";
        background_alpha = "0.0";
        fps_limit = [ 0 120 60 ];
        toggle_fps_limit = "Shift_L+F1";
        vsync = 3;
        autostart_log = 1;
        log_interval = 0;
        output_folder = "${config.home.homeDirectory}/games/mangohud-logs";
      };
    };
  };

  # MangoHud doesn't create the log folder.
  home.file."games/mangohud-logs/.keep".text = "";
}
