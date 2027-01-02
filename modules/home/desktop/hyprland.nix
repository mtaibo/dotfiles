{ lib, pkgs, ... }:
let
  # SUPER+F: a new tab in the Firefox on this workspace (`firefox --new-tab`
  # never reached the running instance), a new window here when Firefox is
  # only open on other workspaces, or Firefox itself on a blank page.
  firefox-tab = pkgs.writeShellScriptBin "firefox-tab" ''
    jq=${pkgs.jq}/bin/jq
    ws=$(hyprctl activeworkspace -j | $jq .id)
    clients=$(hyprctl clients -j)
    here=$($jq -r --argjson ws "$ws" \
      'first(.[] | select(.class == "firefox" and .workspace.id == $ws) | .address) // empty' \
      <<<"$clients")
    if [ -n "$here" ]; then
      hyprctl dispatch focuswindow "address:$here"
      hyprctl dispatch sendshortcut "CTRL, T, address:$here"
    elif $jq -e 'any(.[]; .class == "firefox")' >/dev/null <<<"$clients"; then
      exec firefox --new-window
    else
      exec firefox
    fi
  '';
  # SUPER+M: ends the session's services (bar, wallpaper, widgets) while
  # Hyprland is still there, then Hyprland. Exiting first left them
  # restarting with no display, and the next login came up without the bar.
  hypr-logout = pkgs.writeShellScriptBin "hypr-logout" ''
    systemctl --user stop hyprland-session.target graphical-session.target
    hyprctl dispatch exit
  '';
in {
  home.packages = [ firefox-tab hypr-logout pkgs.grim pkgs.slurp ];

  wayland.windowManager.hyprland = {
    enable = true;
    # Hyprland itself and its portal come from the NixOS module.
    package = null;
    portalPackage = null;

    # If a session still ended badly (not through SUPER+M), its services may
    # have failed too often to be started again: forget that before starting.
    systemd.extraCommands = [
      "systemctl --user stop hyprland-session.target"
      "systemctl --user reset-failed"
      "systemctl --user start hyprland-session.target"
    ];

    # Wallpaper (hyprpaper) and colours come from Stylix; waybar starts as a
    # systemd user service, and so does dunst.
    settings = {
      # A list so each host can add its own monitor rules.
      monitor = [ ",preferred,auto,1" ];

      "$terminal" = "kitty";
      "$browser" = "firefox-tab";
      "$menu" = "vicinae toggle";

      # Steam starts hidden, only its tray icon; SUPER+S shows the window.
      exec-once = [ "steam -silent" ];

      # `bindd` = bind with a description; SUPER+H lists them (see cheatsheet.nix).
      # Descriptions can't contain commas. mkBefore keeps these first in the list.
      bindd = lib.mkBefore ([
        "SUPER, SPACE, Lanzador de aplicaciones, exec, $menu"
        "SUPER, Q, Terminal, exec, $terminal"
        "SUPER, F, Firefox, exec, $browser"
        "SUPER, R, Claude, exec, claude-desktop"
        "SUPER, S, Steam, exec, steam"
        "SUPER, C, Cerrar la ventana, killactive,"
        "SUPER SHIFT, F, Pantalla completa, fullscreen,"
        "SUPER, V, Ventana flotante o en mosaico, togglefloating,"
        "SUPER, L, Bloquear la pantalla, exec, lock-screen"
        "SUPER, M, Salir de Hyprland, exec, hypr-logout"

        ", Print, Captura de una zona al portapapeles, exec, grim -g \"$(slurp)\" - | wl-copy"

        ", XF86AudioRaiseVolume, Subir el volumen, exec, wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%+"
        ", XF86AudioLowerVolume, Bajar el volumen, exec, wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"
        ", XF86AudioMute, Silenciar, exec, wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"
        ", XF86AudioPlay, Reproducir o pausar la música, exec, playerctl play-pause"
        ", XF86AudioNext, Siguiente canción, exec, playerctl next"
        ", XF86AudioPrev, Canción anterior, exec, playerctl previous"

        # Windows with the arrows: SUPER focuses, + SHIFT resizes, + ALT moves.
        "SUPER, left, Foco a la izquierda, movefocus, l"
        "SUPER, down, Foco abajo, movefocus, d"
        "SUPER, up, Foco arriba, movefocus, u"
        "SUPER, right, Foco a la derecha, movefocus, r"

        "SUPER SHIFT, left, Estrechar la ventana, resizeactive, -10 0"
        "SUPER SHIFT, down, Alargar la ventana, resizeactive, 0 10"
        "SUPER SHIFT, up, Acortar la ventana, resizeactive, 0 -10"
        "SUPER SHIFT, right, Ensanchar la ventana, resizeactive, 10 0"

        "SUPER ALT, left, Mover la ventana a la izquierda, movewindow, l"
        "SUPER ALT, down, Mover la ventana abajo, movewindow, d"
        "SUPER ALT, up, Mover la ventana arriba, movewindow, u"
        "SUPER ALT, right, Mover la ventana a la derecha, movewindow, r"
      ]
      # Workspaces 1-9: SUPER + n switches, SUPER + SHIFT + n moves the window
      ++ lib.concatMap (n: [
        "SUPER, ${n}, Ir al escritorio ${n}, workspace, ${n}"
        "SUPER SHIFT, ${n}, Mandar la ventana al escritorio ${n}, movetoworkspace, ${n}"
      ]) (map toString (lib.range 1 9)));

      # Mouse resize/move (hold SUPER and drag)
      bindm = [
        "SUPER, mouse:272, resizewindow"
        "SUPER, mouse:273, movewindow"
      ];

      general = {
        gaps_in = 5;
        gaps_out = 10;
        border_size = 2;
        # Keep borders grey instead of Stylix's accent colour.
        "col.active_border" = lib.mkForce "rgba(ddddddee)";
        "col.inactive_border" = lib.mkForce "rgba(595959aa)";
        layout = "dwindle";
      };

      decoration = {
        rounding = 10;
        # Light blur that also darkens what's behind: shapes still show through
        # glass (terminal, bar, popups) while text on it stays readable, even
        # over a bright wallpaper.
        blur = {
          enabled = true;
          size = 5;
          passes = 2;
          brightness = 0.7;
          contrast = 1.0;
          noise = 0.02;
          vibrancy = 0.1;
          # Firefox's menus are glass too, but not the shadow around them: its
          # opacity is under this.
          popups = true;
          popups_ignorealpha = 0.35;
        };
      };

      # Frosted glass behind the bar, notifications and launcher
      layerrule = [
        "blur, waybar"
        "ignorealpha 0.2, waybar"
        "blurpopups, waybar"
        "blur, notifications"
        "ignorezero, notifications"
        "blur, vicinae"
        "ignorealpha 0, vicinae"
      ];

      # Firefox and Thunderbird mark a tiled window fully opaque, so Hyprland would draw
      # nothing behind its glass; any opacity below 1 makes it blend.
      #
      # Proton games have no system tray to dock into, so Wine draws launcher
      # icons (Ubisoft Connect, EA app) in a small untitled floating window;
      # send it to a special workspace that is never shown and never let it
      # take focus. Ubisoft Connect's own windows (including its notification
      # popup) go there too: Far Cry needs it running but it logs in by
      # itself with the Steam ticket (steam.nix's ubisoft-quiet closes it),
      # and suppressing initial/activation focus keeps it from stealing the
      # keyboard from the game while still allowing manual focus if opened.
      #
      # Games keep rendering on a hidden workspace: otherwise they stall
      # waiting for frames, and after switching back their frame pacing (and
      # the cursor they draw in menus) lags for a while. Exclude Ubisoft
      # Connect and untitled Wine tray windows on special:wine-tray: keeping
      # Ubisoft's hidden Chromium UI rendering burned ~60% CPU, VRAM and RAM.
      #
      # Assetto Corsa (244210) is left out of the tray rules: Content Manager's
      # dropdowns and dialogs are untitled floating Wine windows too, and
      # hidden without focus they block the launcher. Hyprland's RE2 has no
      # lookahead, so the class lists every app id but 244210 digit by digit.
      windowrule =
        let
          trayApps = "^steam_app_([0-9]?[0-9]?[0-9]?[0-9]?[0-9]|[0-9]{7}[0-9]*|[013-9][0-9]{5}|2[0-35-9][0-9]{4}|24[0-35-9][0-9]{3}|244[013-9][0-9]{2}|2442[02-9][0-9]|24421[1-9])$";
        in
        [
        "opacity 0.99 override, class:^(firefox|thunderbird)$"
        # Firefox asks to maximize new windows once they load; tiled ones already
        # fill their place. Fullscreen (videos, F11) is another event.
        "suppressevent maximize, class:^(firefox)$"
        # 1Password's passkey prompts: a panel under the extensions'
        # icons (assets/firefox/extension-popups.js gives them this title).
        "float, class:^(firefox)$, initialTitle:^Extension (popup|columns)$"
        "size 400 640, class:^(firefox)$, initialTitle:^Extension popup$"
        "move 100%-424 136, class:^(firefox)$, initialTitle:^Extension popup$"
        "size 600 450, class:^(firefox)$, initialTitle:^Extension columns$"
        "move 100%-624 136, class:^(firefox)$, initialTitle:^Extension columns$"
        # Thunderbird's questions (passwords, warnings) aren't marked as dialogs.
        "float, class:^(thunderbird)$, title:^(Authentication Required|Enter your password|Mail Server Password|Alert|Confirm).*$"
        "center, class:^(thunderbird)$, title:^(Authentication Required|Enter your password|Mail Server Password|Alert|Confirm).*$"
        "workspace special:wine-tray silent, class:${trayApps}, initialTitle:^$, floating:1"
        "nofocus, class:${trayApps}, initialTitle:^$, floating:1"
        "workspace special:wine-tray silent, class:^(steam_app_[0-9]+|upc\\.exe)$, title:^(Ubisoft Connect.*)$"
        "noinitialfocus, class:^(steam_app_[0-9]+|upc\\.exe)$, title:^(Ubisoft Connect.*)$"
        "suppressevent activate activatefocus, class:^(steam_app_[0-9]+|upc\\.exe)$, title:^(Ubisoft Connect.*)$"
        "renderunfocused, class:^(steam_app_[0-9]+)$, title:negative:^(Ubisoft Connect.*)?$"
      ];

      animations = {
        bezier = [ "snappy, 0.05, 0.9, 0.1, 1.05" ];
        animation = [
          "windows, 1, 3, snappy"
          "windowsOut, 1, 3, snappy"
          "fade, 1, 3, snappy"
          "workspaces, 1, 2, snappy"
          "border, 1, 5, default"
        ];
      };

      # Games: adaptive sync only for fullscreen windows (2) so the desktop
      # stays as it is. Without it, games under 144 FPS stutter. No direct
      # scanout: on NVIDIA it can glitch or slow games.
      misc.vrr = 2;

      input = {
        # Spanish; system-language (language.nix) switches it to "us" and back.
        kb_layout = "es";
        follow_mouse = 1;
      };
    };
  };

  # SUPER+H shows these when the system language is English (language.nix).
  dotfiles.english = {
    "Lanzador de aplicaciones" = "App launcher";
    "Terminal" = "Terminal";
    "Firefox" = "Firefox";
    "Claude" = "Claude";
    "Steam" = "Steam";
    "Cerrar la ventana" = "Close the window";
    "Pantalla completa" = "Fullscreen";
    "Ventana flotante o en mosaico" = "Floating or tiled window";
    "Bloquear la pantalla" = "Lock the screen";
    "Salir de Hyprland" = "Quit Hyprland";
    "Captura de una zona al portapapeles" = "Screenshot of an area to the clipboard";
    "Subir el volumen" = "Volume up";
    "Bajar el volumen" = "Volume down";
    "Silenciar" = "Mute";
    "Reproducir o pausar la música" = "Play or pause the music";
    "Siguiente canción" = "Next song";
    "Canción anterior" = "Previous song";
    "Foco a la izquierda" = "Focus left";
    "Foco abajo" = "Focus down";
    "Foco arriba" = "Focus up";
    "Foco a la derecha" = "Focus right";
    "Estrechar la ventana" = "Make the window narrower";
    "Alargar la ventana" = "Make the window taller";
    "Acortar la ventana" = "Make the window shorter";
    "Ensanchar la ventana" = "Make the window wider";
    "Mover la ventana a la izquierda" = "Move the window left";
    "Mover la ventana abajo" = "Move the window down";
    "Mover la ventana arriba" = "Move the window up";
    "Mover la ventana a la derecha" = "Move the window right";
  } // lib.listToAttrs (lib.concatMap (n: [
    (lib.nameValuePair "Ir al escritorio ${n}" "Go to workspace ${n}")
    (lib.nameValuePair "Mandar la ventana al escritorio ${n}" "Send the window to workspace ${n}")
  ]) (map toString (lib.range 1 9)));
}
