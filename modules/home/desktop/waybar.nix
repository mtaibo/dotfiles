{ config, lib, pkgs, osConfig ? null, ... }:
let
  c = config.lib.stylix.colors;
  # "rrggbb" -> "r, g, b" so the CSS can use rgba() with Stylix colours.
  rgb = name: "${c."${name}-rgb-r"}, ${c."${name}-rgb-g"}, ${c."${name}-rgb-b"}";
  accentCss = "${config.xdg.configHome}/waybar/matugen-colors.css";
  sansFont = config.stylix.fonts.sansSerif.name;
  iconFont = "JetBrainsMono Nerd Font Propo";
  # Icons built via JSON escapes so PUA Nerd Font glyphs never get stripped.
  cpuIcon = builtins.fromJSON ''"\uf4bc"'';
  gpuIcon = builtins.fromJSON ''"\udb80\udf79"'';

  # Crisp isometric Minecraft grass block icon rendered natively by GTK CSS.
  mcGrassSvg = pkgs.writeText "minecraft-grass.svg" ''
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">
      <polygon points="12,2 21,6.8 12,11.6 3,6.8" fill="#73c959"/>
      <polygon points="3,6.8 12,11.6 12,22 3,17.2" fill="#8f603a"/>
      <polygon points="21,6.8 12,11.6 12,22 21,17.2" fill="#6b4528"/>
      <polygon points="3,6.8 12,11.6 12,15.0 9.6,13.7 9.6,12.5 7.2,11.2 7.2,12.6 5.2,11.5 5.2,10.0 3,8.8" fill="#59ad42"/>
      <polygon points="21,6.8 12,11.6 12,15.0 14.4,13.7 14.4,12.5 16.8,11.2 16.8,12.4 18.8,11.3 18.8,9.9 21,8.8" fill="#448c32"/>
      <polyline points="3,6.8 12,11.6 21,6.8" fill="none" stroke="#9be382" stroke-width="0.6" stroke-opacity="0.7"/>
    </svg>
  '';

  # Fortnite island, only where eac.nix installs `fortnite` and its icon.
  hasFortnite = osConfig != null && (osConfig.eacnix.enable or false);
  hasBattery = osConfig != null && (osConfig.services.upower.enable or false);
  # The game's own icon, copied from the install by `fortnite-icon` (eac.nix).
  fortniteIconFile = "${config.xdg.dataHome}/icons/hicolor/256x256/apps/fortnite.png";

  # The player island: title and artist (40 characters at most) with a note,
  # or a pause icon when paused; YouTube videos show a Play/Pause icon and
  # "YouTube Video" (full title stays in the tooltip and popup); nothing
  # (so the island hides) when nothing plays. `media-info` comes from eww.nix.
  media = pkgs.writeShellApplication {
    name = "waybar-media";
    runtimeInputs = [ pkgs.jq ];
    text = ''
      media-info | jq -c '
        def esc: gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;");
        def is_yt: ((.url // "") | test("^https?://((www|m)\\.)?youtube\\.com/|^https?://youtu\\.be/"));
        if .status == "None" or .title == "" then {text: ""} else
          (.title + (if .artist != "" then " - " + .artist else "" end)) as $full
          | ($full | if length > 40 then .[0:39] + "…" else . end) as $short
          | if is_yt then
              {
                text: ((if .status == "Playing" then "\udb81\udc0a" else "\udb80\udfe4" end) + "  YouTube Video"),
                tooltip: ($full | esc),
                class: [(.status | ascii_downcase), "youtube"]
              }
            else
              {
                text: ((if .status == "Playing" then "\udb81\udf5a" else "\udb80\udfe4" end) + "  " + ($short | esc)),
                tooltip: ($full | esc),
                class: (.status | ascii_downcase)
              }
            end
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
    runtimeInputs = [ pkgs.coreutils ];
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
        text="${cpuIcon} $shown°"
        tip="CPU: $shown °C ($([ -n "$en" ] && echo "peak" || echo "pico") $cpu °C)"
        if [ "$shown" -ge 90 ]; then class=hot; elif [ "$shown" -ge 80 ]; then class=warm; fi
      fi
      if [ -n "$gpu" ]; then
        text="$text  ${gpuIcon} $gpu°"; tip="$tip\nGPU: $gpu °C"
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
    # wrapped to run on the NVIDIA card (modules/nixos/nvidia.nix).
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
    "SUPER, N, Mostrar u ocultar la barra, exec, pkill -u $USER -USR1 -x .waybar-wrapped"
  ];
  dotfiles.english."Mostrar u ocultar la barra" = "Show or hide the bar";

  programs.waybar = {
    enable = true;
    systemd.enable = true;

    settings.main = {
      layer = "top";
      position = "top";
      margin-top = 8;
      margin-left = 10;
      margin-right = 10;
      spacing = 0;
      fixed-center = true;

      modules-left = [ "custom/clock" "custom/temps" ]
        ++ lib.optional hasRgb "custom/leds" ++ [ "custom/media" ];
      modules-center = [ "hyprland/workspaces" ];
      modules-right = [ "custom/recording" "group/games" "custom/bluetooth" "custom/language" ]
        ++ lib.optionals hasBattery [ "network" "battery" ]
        ++ [ "pulseaudio" ];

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

      # Minecraft, Fortnite and tray apps (Steam, Cider…) share one glass pill.
      "group/games" = {
        orientation = "horizontal";
        modules = [ "custom/minecraft" ] ++ lib.optional hasFortnite "custom/fortnite" ++ [ "tray" ];
      };

      # Fortnite (eac.nix): on the normal boot it asks and reboots into NixOS
      # EAC, which opens the game after logging in; on NixOS EAC it opens the
      # game straight away, with Heroic hidden. The icon is painted via CSS.
      "custom/fortnite" = lib.mkIf hasFortnite {
        format = " ";
        tooltip-format = "Fortnite";
        on-click = "hyprctl dispatch exec fortnite";
      };

      # Minecraft: a click opens the menu (see minecraftMenu above). Waybar
      # waits on a menu action's output, so a launcher started directly froze
      # the whole bar until it quit; Hyprland starts it instead.
      # The grass block icon is painted via CSS background-image on the space.
      "custom/minecraft" = {
        format = " ";
        tooltip-format = "Minecraft";
        menu = "on-click";
        menu-file = "${minecraftMenu}";
        menu-actions = {
          diosesmon = "hyprctl dispatch exec ${diosesmon}/bin/diosesmon";
          launcher = "hyprctl dispatch exec prismlauncher";
        };
      };

      # Only apps running in the background (Steam, Claude, Cider…).
      tray = {
        icon-size = 19;
        spacing = 4;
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

      # The volume; a click opens the popup (audio.nix) with a slider and the
      # outputs and inputs, a right click mutes it.
      network = lib.mkIf hasBattery {
        format-wifi = "󰖩 {signalStrength}%";
        format-ethernet = "󰈀";
        format-disconnected = "󰖪";
        tooltip-format-wifi = "{essid} ({signalStrength}%)\n{ipaddr}";
        tooltip-format-ethernet = "{ifname}: {ipaddr}";
        tooltip-format-disconnected = "Sin conexión";
      };

      battery = lib.mkIf hasBattery {
        states = {
          warning = 25;
          critical = 10;
        };
        format = "{icon} {capacity}%";
        format-charging = "󰂄 {capacity}%";
        format-plugged = "󰚥 {capacity}%";
        format-icons = [ "󰁺" "󰁼" "󰁾" "󰂀" "󰁹" ];
      };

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
        font-family: "${sansFont}", "${iconFont}";
        font-size: 16px;
        font-weight: 500;
      }

      window#waybar {
        background: transparent;
        color: rgba(242, 242, 247, 0.94);
      }

      /* Floating frosted-glass pills with subtle vertical sheen and top specular
         rim over Hyprland's blur. No outer drop shadow so Hyprland's blur stays
         strictly clipped inside the rounded pill edges. */
      #custom-clock,
      #custom-temps,
      #custom-leds,
      #games,
      #custom-bluetooth,
      #custom-language,
      #network,
      #battery,
      #workspaces,
      #pulseaudio,
      #custom-media {
        background: linear-gradient(
          180deg,
          rgba(56, 56, 62, 0.56) 0%,
          rgba(${rgb "base00"}, 0.48) 100%
        );
        border: 1px solid rgba(255, 255, 255, 0.16);
        border-top-color: rgba(255, 255, 255, 0.26);
        border-radius: 999px;
        box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.16);
        padding: 10px 18px;
        margin-left: 6px;
        color: rgba(242, 242, 247, 0.94);
        transition: background 140ms ease, border-color 140ms ease, color 140ms ease;
      }

      #custom-clock {
        margin-left: 0;
        font-weight: 600;
      }

      #custom-leds,
      #custom-bluetooth {
        padding: 10px 16px;
      }

      #games {
        padding: 5px 8px;
      }

      /* No hover highlight in the games pill: Minecraft's and the tray apps'
         menus are GTK popups, and closing one by clicking elsewhere never
         tells the bar the pointer left, so the highlight stayed on. */
      #games #custom-minecraft {
        min-width: 20px;
        min-height: 20px;
        padding: 5px 7px;
        border-radius: 999px;
        background-image: url("file://${mcGrassSvg}");
        background-repeat: no-repeat;
        background-position: center;
        background-size: 19px 19px;
      }

      #games #custom-fortnite {
        min-width: 20px;
        min-height: 20px;
        padding: 5px 7px;
        border-radius: 999px;
        background-image: url("file://${fortniteIconFile}");
        background-repeat: no-repeat;
        background-position: center;
        background-size: 19px 19px;
      }

      #games #tray {
        padding: 0 2px 0 2px;
      }

      #games #tray > * {
        padding: 5px 6px;
        border-radius: 999px;
      }

      #custom-leds:hover,
      #custom-bluetooth:hover,
      #custom-language:hover,
      #pulseaudio:hover,
      #custom-media:hover {
        background: linear-gradient(
          180deg,
          rgba(74, 74, 82, 0.64) 0%,
          rgba(${rgb "base01"}, 0.56) 100%
        );
        border-color: rgba(255, 255, 255, 0.26);
        border-top-color: rgba(255, 255, 255, 0.34);
      }

      #workspaces {
        padding: 5px 6px;
      }

      #workspaces button {
        padding: 5px 13px;
        margin: 0 2px;
        border-radius: 999px;
        color: rgba(235, 235, 242, 0.92);
        font-weight: 500;
        transition: background 140ms ease, color 140ms ease, padding 160ms ease;
      }

      /* Workspaces without windows fade to muted grey. */
      #workspaces button.empty {
        color: rgba(178, 178, 188, 0.65);
      }

      #workspaces button:hover {
        background: rgba(255, 255, 255, 0.12);
        color: #ffffff;
      }

      #workspaces button.active {
        padding: 5px 18px;
        color: #161618;
        font-weight: 600;
        background: @accent;
        box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.38);
      }

      #workspaces button.active:hover {
        background: @accent;
        color: #161618;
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
        color: rgba(178, 178, 188, 0.65);
      }

      #battery.warning {
        color: ${c.withHashtag.base09};
      }

      #battery.critical {
        color: ${c.withHashtag.base08};
      }

      #pulseaudio.muted {
        color: ${c.withHashtag.base08};
      }

      #custom-bluetooth.off {
        color: rgba(178, 178, 188, 0.65);
      }

      #custom-bluetooth.connected {
        color: @accent;
      }

      #custom-media.paused {
        color: rgba(178, 178, 188, 0.70);
      }

      tooltip {
        background: linear-gradient(
          180deg,
          rgba(56, 56, 62, 0.86) 0%,
          rgba(${rgb "base00"}, 0.82) 100%
        );
        border: 1px solid rgba(255, 255, 255, 0.16);
        border-top-color: rgba(255, 255, 255, 0.24);
        border-radius: 14px;
        box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.14);
        padding: 8px 14px;
      }

      tooltip label {
        color: rgba(242, 242, 247, 0.94);
        font-size: 13px;
      }

      menu {
        background: linear-gradient(
          180deg,
          rgba(56, 56, 62, 0.88) 0%,
          rgba(${rgb "base00"}, 0.84) 100%
        );
        border: 1px solid rgba(255, 255, 255, 0.16);
        border-top-color: rgba(255, 255, 255, 0.26);
        border-radius: 18px;
        box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.14);
        padding: 6px;
      }

      menu separator {
        background: rgba(255, 255, 255, 0.12);
        min-height: 1px;
        margin: 5px 10px;
      }

      menu menuitem {
        padding: 8px 14px;
        border-radius: 999px;
        font-size: 14px;
        font-weight: 500;
        color: rgba(242, 242, 247, 0.94);
        transition: background 120ms ease, color 120ms ease;
      }

      menu menuitem:hover {
        background: @accent;
        color: #161618;
      }

      menu menuitem:hover label {
        color: #161618;
        font-weight: 600;
      }

      menu menuitem:disabled label {
        color: rgba(178, 178, 188, 0.45);
      }
    '';
  };
}
