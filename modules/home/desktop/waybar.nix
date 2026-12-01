{ config, lib, pkgs, osConfig ? null, ... }:
let
  c = config.lib.stylix.colors;
  # "rrggbb" -> "r, g, b" so the CSS can use rgba() with Stylix colours.
  rgb = name: "${c."${name}-rgb-r"}, ${c."${name}-rgb-g"}, ${c."${name}-rgb-b"}";
  accentCss = "${config.xdg.configHome}/waybar/matugen-colors.css";
  font = "JetBrainsMono Nerd Font Propo";
  # A little rounder than the windows.
  radius = config.wayland.windowManager.hyprland.settings.decoration.rounding + 6;

  # Bell for the bar: dunst's history count, or what's queued while
  # "do not disturb" (dunst paused) is on.
  notifications = pkgs.writeShellApplication {
    name = "waybar-notifications";
    runtimeInputs = [ pkgs.dunst ];
    text = ''
      en=$([ "$(cat "$XDG_RUNTIME_DIR/system-language" 2>/dev/null)" = en ] && echo 1 || true)
      if [ "$(dunstctl is-paused)" = true ]; then
        n=$(dunstctl count waiting)
        state=dnd
        tip=$([ -n "$en" ] && echo "Do not disturb · $n waiting" || echo "No molestar · $n pendientes")
      else
        n=$(dunstctl count history)
        state=$([ "$n" -gt 0 ] && echo notification || echo none)
        tip=$([ -n "$en" ] && echo "$n recent notifications" || echo "$n notificaciones recientes")
      fi
      if [ "$n" -gt 0 ]; then n="$n "; else n=""; fi
      if [ -n "$en" ]; then
        tip="$tip\nClick: do not disturb · Right: show the last one · Middle: clear"
      else
        tip="$tip\nClic: no molestar · Derecho: mostrar la última · Central: borrar"
      fi
      printf '{"text":"%s","alt":"%s","class":"%s","tooltip":"%s"}\n' "$n" "$state" "$state" "$tip"
    '';
  };

  # The player island: title and artist (40 characters at most) with a note,
  # or a pause icon when paused; nothing (so the island hides) when nothing
  # plays. `media-info` comes from eww.nix.
  media = pkgs.writeShellApplication {
    name = "waybar-media";
    runtimeInputs = [ pkgs.jq ];
    text = ''
      media-info | jq -c '
        def esc: gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;");
        if .status == "None" or .title == "" then {text: ""} else
          (.title + (if .artist != "" then " - " + .artist else "" end)) as $full
          | ($full | if length > 40 then .[0:39] + "…" else . end) as $short
          | {
              text: ((if .status == "Playing" then "󰝚" else "󰏤" end) + "  " + ($short | esc)),
              tooltip: ($full | esc),
              class: (.status | ascii_downcase)
            }
        end'
    '';
  };

  # Always date and time, capitalised the way I write it ("Sábado, 24 de
  # Octubre 09:19", or "Saturday, October 24 09:19" in English); waybar's clock
  # can only give lowercase Spanish names. The tooltip is the month's calendar.
  clock = pkgs.writeShellApplication {
    name = "waybar-clock";
    runtimeInputs = with pkgs; [ coreutils gnused util-linux jq ];
    text = ''
      if [ "$(cat "$XDG_RUNTIME_DIR/system-language" 2>/dev/null)" = en ]; then
        export LC_TIME=en_US.UTF-8
        text=$(date "+%A, %B %-d %H:%M")
      else
        export LC_TIME=es_ES.UTF-8
        text=$(date "+%A, %-d de %B %H:%M" | sed "s/^./\\u&/; s/ de \\(.\\)/ de \\u\\1/")
      fi
      cal=$(cal -m | sed "s/ *$//; 1s/^\\( *\\)\\(.\\)/\\1\\u\\2/")
      jq -cn --arg t "  $text" --arg c "<tt>$cal</tt>" '{text: $t, tooltip: $c}'
    '';
  };

  # CPU and GPU temperatures next to the clock, read straight from the
  # kernel (coretemp) and the NVIDIA driver; no GPU part on a machine without
  # nvidia-smi. Turns orange from 80 °C and red from 90 °C (CPU) / 83 °C (GPU).
  # The CPU figure is the package temperature smoothed over ~10 s (moving
  # average, kept in $XDG_RUNTIME_DIR): the raw value is the hottest spot on
  # the die and jumps with whichever core is busy that instant. The tooltip
  # also shows that instant peak.
  # Where the it87 driver reads the desktop's board (motherboard.nix), the
  # tooltip adds the pump (CPU_FAN) and the case fans.
  temps = pkgs.writeShellApplication {
    name = "waybar-temps";
    runtimeInputs = with pkgs; [ coreutils gnugrep ];
    text = ''
      cpu=""; board=""
      for h in /sys/class/hwmon/hwmon*; do
        case "$(cat "$h/name")" in
          coretemp) cpu=$(( $(cat "$h/temp1_input") / 1000 )) ;;
          it8689 | it8689_*) board=$h ;;  # newer it87 appends the board id
        esac
      done
      smi=$(command -v nvidia-smi || echo /run/current-system/sw/bin/nvidia-smi)
      gpu=$("$smi" --query-gpu=temperature.gpu --format=csv,noheader,nounits 2>/dev/null | head -n1 || true)
      text=""; tip=""; class=ok
      en=$([ "$(cat "$XDG_RUNTIME_DIR/system-language" 2>/dev/null)" = en ] && echo 1 || true)
      if [ -n "$cpu" ]; then
        # Moving average in tenths of a degree: each 3 s sample weighs 1/4.
        state="$XDG_RUNTIME_DIR/waybar-cpu-temp"
        avg=$(cat "$state" 2>/dev/null || echo $(( cpu * 10 )))
        avg=$(( (avg * 3 + cpu * 10) / 4 ))
        echo "$avg" > "$state"
        shown=$(( (avg + 5) / 10 ))
        text="󰻠 $shown°"
        tip="CPU: $shown °C ($([ -n "$en" ] && echo "peak" || echo "pico") $cpu °C)"
        if [ "$shown" -ge 90 ]; then class=hot; elif [ "$shown" -ge 80 ]; then class=warm; fi
      fi
      if [ -n "$gpu" ]; then
        text="$text  󰢮 $gpu°"; tip="$tip\nGPU: $gpu °C"
        if [ "$gpu" -ge 83 ]; then class=hot; elif [ "$gpu" -ge 80 ] && [ "$class" = ok ]; then class=warm; fi
      fi
      if [ -n "$board" ]; then
        fans=$(cat "$board"/fan[234]_input 2>/dev/null | paste -sd/ || true)
        tip="$tip\n$([ -n "$en" ] && echo Pump || echo Bomba): $(cat "$board/fan1_input") rpm"
        tip="$tip\n$([ -n "$en" ] && echo Fans || echo Ventiladores): $fans rpm"
      fi
      printf '{"text":"%s","tooltip":"%s","class":"%s"}\n' "$text" "$tip" "$class"
    '';
  };

  # LED island, only where the system sets the LEDs (motherboard.nix): a bulb
  # in the general colour (an empty one when everything is off); a click
  # opens the popup (leds.nix).
  hasRgb = osConfig != null && osConfig.systemd.services ? rgb-color;
  leds = pkgs.writeShellApplication {
    name = "waybar-leds";
    excludeShellChecks = [ "SC2016" ];
    runtimeInputs = [ pkgs.jq ];
    text = ''
      /run/current-system/sw/bin/rgb-set status | jq -c '
        (if .lang == "en" then "Click: LED settings" else "Clic: ajustes de los LEDs" end) as $click
        | if .on then
            {text: "<span foreground=\"#\(.color)\">󰌵</span>", class: "on",
             tooltip: "LEDs: #\(.color)\n\($click)"}
          else
            {text: "󰌶", class: "off",
             tooltip: ((if .lang == "en" then "LEDs off" else "LEDs apagados" end) + "\n" + $click)}
          end'
    '';
  };

  # "Diosesmon" from the menu: starts the instance made from the server's
  # modpack straight into the server. On a machine without it yet, it imports
  # the pack's CurseForge zip from ~/downloads instead; Prism then picks up the
  # mods CurseForge won't hand out (downloaded by hand next to the zip).
  diosesmon = pkgs.writeShellApplication {
    name = "diosesmon";
    # prismlauncher comes from the system PATH, so on the laptop it is the one
    # wrapped to run on the NVIDIA card (nixos/desktop/nvidia.nix).
    runtimeInputs = with pkgs; [ libnotify gnugrep coreutils findutils ];
    text = ''
      instances="''${XDG_DATA_HOME:-$HOME/.local/share}/PrismLauncher/instances"
      cfg=$(grep -l '^ManagedPackName=Diosesmon' "$instances"/*/instance.cfg 2>/dev/null | head -n1 || true)
      if [ -n "$cfg" ]; then
        exec prismlauncher --launch "$(basename "$(dirname "$cfg")")" --server mc.diosesmon.net
      fi
      zip=$(find "$HOME/downloads" -maxdepth 1 -name 'Diosesmon-Official-PRO-*.zip' | sort -V | tail -n1)
      if [ -n "$zip" ]; then
        exec prismlauncher --import "$zip"
      fi
      if [ "$(cat "$XDG_RUNTIME_DIR/system-language" 2>/dev/null)" = en ]; then
        msg="Not installed: put the modpack zip (Diosesmon-Official-PRO-*.zip) in ~/downloads."
      else
        msg="No está instalado: pon el zip del modpack (Diosesmon-Official-PRO-*.zip) en ~/downloads."
      fi
      notify-send -i minecraft "Diosesmon" "$msg"
      exec prismlauncher
    '';
  };

  # Minecraft island: a click opens a menu like Steam's tray icon. "Diosesmon"
  # starts that instance (the server's CurseForge modpack, Cobblemon) straight
  # into Vegetta's server, with no launcher window; "Prism Launcher" opens it.
  minecraftMenu = pkgs.writeText "waybar-minecraft-menu.xml" ''
    <?xml version="1.0" encoding="UTF-8"?>
    <interface>
      <object class="GtkMenu" id="menu">
        <child>
          <object class="GtkMenuItem" id="diosesmon">
            <property name="label">Diosesmon</property>
          </object>
        </child>
        <child>
          <object class="GtkSeparatorMenuItem" id="separator"/>
        </child>
        <child>
          <object class="GtkMenuItem" id="launcher">
            <property name="label">Prism Launcher</property>
          </object>
        </child>
      </object>
    </interface>
  '';

in {
  home.packages = [ pkgs.nerd-fonts.jetbrains-mono pkgs.playerctl ];

  # `playerctl` follows the player in use through it.
  services.playerctld.enable = true;

  # The colours come from the wallpaper (matugen, see wallpaper.nix). Until
  # the first wallpaper is set, or after the template gains new names,
  # Stylix's colours stand in.
  home.activation.waybarAccentDefault = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if ! grep -qs "define-color island" ${accentCss}; then
      run mkdir -p "$(dirname ${accentCss})"
      run sh -c 'cat > ${accentCss} <<EOF
    @define-color accent ${c.withHashtag.base0D};
    @define-color accent_fixed ${c.withHashtag.base0D};
    @define-color surface ${c.withHashtag.base00};
    @define-color island ${c.withHashtag.base01};
    @define-color text ${c.withHashtag.base05};
    @define-color muted ${c.withHashtag.base03};
    EOF'
    fi
  '';

  # Copied from rice-reference-2 (JaKooLit's "window middle" layout with the
  # "islands" style): no bar background, every module is its own dark
  # rounded island tinted by the wallpaper. Clock and the music player on the
  # left, the workspaces in the middle (instead of the original's focused
  # window), background apps, Bluetooth, keyboard layout, notifications and
  # volume on the right; no power button.
  # SUPER+N hides and shows the bar.
  wayland.windowManager.hyprland.settings.bindd = [
    "SUPER, N, Mostrar u ocultar la barra, exec, pkill -USR1 -x .waybar-wrapped"
  ];
  dotfiles.english."Mostrar u ocultar la barra" = "Show or hide the bar";

  programs.waybar = {
    enable = true;
    systemd.enable = true;

    settings.main = {
      layer = "top";
      position = "top";
      margin-top = 6;
      margin-left = 10;
      margin-right = 10;
      spacing = 0;
      fixed-center = true;

      modules-left = [ "custom/clock" "custom/temps" ]
        ++ lib.optional hasRgb "custom/leds" ++ [ "custom/media" ];
      modules-center = [ "hyprland/workspaces" ];
      modules-right = [ "custom/recording" "custom/minecraft" "tray" "custom/bluetooth" "custom/language" "custom/notifications" "pulseaudio" ];

      "custom/clock" = {
        exec = "${clock}/bin/waybar-clock";
        return-type = "json";
        interval = 5;
        signal = 8;
      };

      "custom/temps" = {
        exec = "${temps}/bin/waybar-temps";
        return-type = "json";
        interval = 3;
      };

      "custom/leds" = lib.mkIf hasRgb {
        exec = "${leds}/bin/waybar-leds";
        return-type = "json";
        interval = "once";
        signal = 12;
        on-click = "leds-popup";
      };

      # What's playing (hidden when nothing is); a click opens the popup. It reads
      # the popup's `media-info` (eww.nix) rather than waybar's mpris module,
      # because Cider's MPRIS metadata goes empty after skipping a song.
      "custom/media" = {
        exec = "${media}/bin/waybar-media";
        return-type = "json";
        interval = 2;
        on-click = "media-popup";
        on-click-middle = "playerctl play-pause";
        on-click-right = "playerctl next";
      };

      # Minecraft: a click opens the menu (see minecraftMenu above). Waybar
      # waits on a menu action's output, so a launcher started directly froze
      # the whole bar until it quit; Hyprland starts it instead.
      "custom/minecraft" = {
        format = "󰍳";
        tooltip-format = "Minecraft";
        menu = "on-click";
        menu-file = "${minecraftMenu}";
        menu-actions = {
          diosesmon = "hyprctl dispatch exec ${diosesmon}/bin/diosesmon";
          launcher = "hyprctl dispatch exec prismlauncher";
        };
      };

      # Only apps running in the background (Claude, Cider…).
      tray = {
        icon-size = 20;
        spacing = 8;
      };

      # Bluetooth (bluetooth.nix): a click opens the popup with the devices,
      # to connect them; a right click turns it on or off.
      "custom/bluetooth" = {
        exec = "waybar-bluetooth";
        return-type = "json";
        interval = 5;
        signal = 10;
        on-click = "bluetooth-popup";
        on-click-right = "bluetooth-power";
      };

      # ES or EN, keyboard and system language together (language.nix); a
      # click switches both. It shows that script's choice, not Hyprland's
      # layout events, which come from whichever keyboard changed last.
      "custom/language" = {
        exec = "system-language status";
        return-type = "json";
        interval = "once";
        signal = 9;
        on-click = "system-language";
      };

      "hyprland/workspaces" = {
        format = "{name}";
        on-click = "activate";
        on-scroll-up = "hyprctl dispatch workspace e+1";
        on-scroll-down = "hyprctl dispatch workspace e-1";
        sort-by-number = true;
        # 1-4 always, on every bar. ("*" = 4 numbers them per monitor, so a
        # second monitor got 5-8, and kept them after the laptop screen went off.)
        persistent-workspaces = lib.genAttrs [ "1" "2" "3" "4" ] (_: [ ]);
      };

      "custom/notifications" = {
        exec = "${notifications}/bin/waybar-notifications";
        return-type = "json";
        interval = 1;
        format = "{text}{icon}";
        format-icons = {
          none = "󰂚";
          notification = "󱅫";
          dnd = "󰂛";
        };
        on-click = "dunstctl set-paused toggle";
        on-click-right = "dunstctl history-pop";
        on-click-middle = "dunstctl history-clear";
      };

      # The volume; a click opens the popup (audio.nix) with a slider and the
      # outputs and inputs, a right click mutes it.
      pulseaudio = {
        format = "{icon} {volume}%";
        format-muted = "󰝟 {volume}%";
        format-icons = {
          headphone = "󰋋";
          headset = "󰋋";
          default = [ "󰕿" "󰖀" "󰕾" ];
        };
        tooltip = false;
        on-click = "audio-popup";
        on-click-right = "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle";
        scroll-step = 5;
      };

    };

    style = ''
      @import url("file://${accentCss}");

      * {
        all: unset;
        font-family: "${font}";
        font-size: 17px;
        font-weight: bold;
      }

      window#waybar {
        background: transparent;
        color: @text;
      }

      /* Islands: one dark, wallpaper-tinted pill per module. */
      #custom-clock,
      #custom-temps,
      #custom-leds,
      #custom-minecraft,
      #tray,
      #custom-bluetooth,
      #custom-language,
      #workspaces,
      #custom-notifications,
      #pulseaudio,
      #custom-media {
        background: alpha(@island, 0.75);
        border-radius: ${toString radius}px;
        padding: 12px 20px;
        margin-left: 5px;
      }

      #custom-clock {
        margin-left: 0;
      }

      #workspaces {
        padding: 8px 12px;
      }

      #workspaces button {
        padding: 4px 8px;
        margin: 0 2px;
        border-radius: ${toString (radius - 4)}px;
        color: @text;
        transition: all 0.5s cubic-bezier(.55, -0.68, .48, 1.682);
      }

      /* Workspaces without windows fade to grey. */
      #workspaces button.empty {
        color: @muted;
      }

      #workspaces button:hover {
        color: @accent;
      }

      #workspaces button.active {
        padding: 4px 14px;
        color: @surface;
        background: alpha(@accent_fixed, 0.75);
        transition: all 0.3s cubic-bezier(.55, -0.68, .48, 1.682);
      }

      #workspaces button.urgent {
        color: @accent;
      }

      #custom-temps.warm {
        color: ${c.withHashtag.base09};
      }

      #custom-temps.hot {
        color: ${c.withHashtag.base08};
      }

      #custom-leds.off {
        color: @muted;
      }

      #pulseaudio.muted {
        color: ${c.withHashtag.base08};
      }

      #custom-notifications.dnd {
        color: @muted;
      }

      #custom-bluetooth.off {
        color: @muted;
      }

      #custom-bluetooth.connected {
        color: @accent;
      }

      #custom-media.paused {
        color: @muted;
      }

      tooltip {
        background: rgba(0, 0, 0, 0.8);
        border-radius: ${toString radius}px;
        padding: 8px 12px;
      }

      tooltip label {
        color: @text;
      }

      menu {
        background: rgba(${rgb "base00"}, 0.92);
        border-radius: 12px;
        padding: 6px;
      }

      menu menuitem {
        padding: 4px 10px;
        border-radius: 8px;
      }

      menu menuitem:hover {
        background: alpha(@accent, 0.25);
      }
    '';
  };
}
