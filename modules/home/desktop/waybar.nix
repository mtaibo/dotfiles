{ config, lib, pkgs, osConfig ? null, ... }:
let
  c = config.lib.stylix.colors;
  sansFont = config.stylix.fonts.sansSerif.name;
  inherit (config.dotfiles) icons;
  i = icons.glyph;

  # Fortnite's button, only where eac.nix installs `fortnite`.
  hasFortnite = osConfig != null && (osConfig.eacnix.enable or false);
  hasBattery = osConfig != null && (osConfig.services.upower.enable or false);
  # The player island: title and artist (40 characters at most) with a note,
  # or a pause icon when paused; YouTube videos show a film and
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
                text: ((if .status == "Playing" then "${i.film}" else "${i.pause}" end) + " YouTube Video"),
                tooltip: ($full | esc),
                class: [(.status | ascii_downcase), "youtube"]
              }
            else
              {
                text: ((if .status == "Playing" then "${i.music}" else "${i.pause}" end) + " " + ($short | esc)),
                tooltip: ($full | esc),
                class: (.status | ascii_downcase)
              }
            end
        end'
    '';
  };

  # Always date and time, capitalised the way I write it ("Sábado, 24 de
  # Octubre 09:19", or "Saturday, October 24 09:19" in English); waybar's clock
  # can only give lowercase Spanish names. A click opens the month
  # (calendar.nix).
  clock = pkgs.writeShellApplication {
    name = "waybar-clock";
    runtimeInputs = with pkgs; [ coreutils gnused jq ];
    text = ''
      if [ "$(cat "$XDG_RUNTIME_DIR/system-language" 2>/dev/null)" = en ]; then
        export LC_TIME=en_US.UTF-8
        text=$(date "+%A, %B %-d %H:%M")
      else
        export LC_TIME=es_ES.UTF-8
        text=$(date "+%A, %-d de %B %H:%M" | sed "s/^./\\u&/; s/ de \\(.\\)/ de \\u\\1/")
      fi
      jq -cn --arg t "${i.clock} $text" '{text: $t}'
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
        text="${i.cpu} $shown°"
        tip="CPU: $shown °C ($([ -n "$en" ] && echo "peak" || echo "pico") $cpu °C)"
        if [ "$shown" -ge 90 ]; then class=hot; elif [ "$shown" -ge 80 ]; then class=warm; fi
      fi
      if [ -n "$gpu" ]; then
        text="$text  ${i.gpu} $gpu°"; tip="$tip\nGPU: $gpu °C"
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

  # LED button, only where the system sets the LEDs (motherboard.nix): a bulb,
  # crossed out when everything is off; a click opens the popup (leds.nix).
  hasRgb = osConfig != null && osConfig.systemd.services ? rgb-color;
  leds = pkgs.writeShellApplication {
    name = "waybar-leds";
    excludeShellChecks = [ "SC2016" ];
    runtimeInputs = [ pkgs.jq ];
    text = ''
      /run/current-system/sw/bin/rgb-set status | jq -c '
        (if .lang == "en" then "Click: LED settings" else "Clic: ajustes de los LEDs" end) as $click
        | if .on then
            {text: "${i.lightbulb}", class: "on",
             tooltip: "LEDs: #\(.color)\n\($click)"}
          else
            {text: "${i.lightbulb-off}", class: "off",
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

  # Minecraft's button: a click opens a menu like Steam's tray icon. "Diosesmon"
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

  # Floating glass islands over the wallpaper, in TPCloud's style: flat glass,
  # one thin edge, line icons (icons.nix) and its blue for what's active. The
  # clock, the machine (temperatures and LEDs) and the player on the left, the
  # workspaces in the middle, games and background apps on the right, and the
  # controls (Bluetooth, language, volume) together at the end.
  # SUPER+N hides and shows the bar.
  wayland.windowManager.hyprland.settings.bindd = [
    "SUPER, N, Mostrar u ocultar la barra, exec, pkill -u $USER -USR1 -x .waybar-wrapped"
  ];
  dotfiles.english."Mostrar u ocultar la barra" = "Show or hide the bar";

  # A reload isn't enough when the icons change: it keeps the old font.
  systemd.user.services.waybar.Unit.X-Restart-Triggers = [ "${icons.font}" ];

  programs.waybar = {
    enable = true;
    systemd.enable = true;
    # Lets the tray keep the icons set below, which Waybar drops as soon as the
    # app updates its own, and leaves any other app out.
    package = pkgs.waybar.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [ ../../../assets/waybar/tray-icons.patch ];
    });

    settings.main = {
      layer = "top";
      position = "top";
      margin-top = 8;
      margin-left = 10;
      margin-right = 10;
      spacing = 0;
      fixed-center = true;

      modules-left = [ "custom/clock" "group/machine" "custom/media" ];
      modules-center = [ "hyprland/workspaces" ];
      modules-right = [ "custom/recording" "group/games" "group/controls" ];

      "group/machine" = {
        orientation = "horizontal";
        modules = [ "custom/temps" ] ++ lib.optional hasRgb "custom/leds";
      };

      "group/controls" = {
        orientation = "horizontal";
        modules = [ "custom/bluetooth" "custom/language" ]
          ++ lib.optionals hasBattery [ "network" "battery" ]
          ++ [ "pulseaudio" ];
      };

      "custom/clock" = {
        exec = "${clock}/bin/waybar-clock";
        return-type = "json";
        interval = 5;
        signal = 8;
        tooltip = false;
        on-click = "calendar-popup";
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

      # Minecraft, Fortnite and Steam (from the tray).
      "group/games" = {
        orientation = "horizontal";
        modules = [ "custom/minecraft" ] ++ lib.optional hasFortnite "custom/fortnite" ++ [ "tray" ];
      };

      # Fortnite (eac.nix): on the normal boot it asks and reboots into NixOS
      # EAC, which opens the game after logging in; on NixOS EAC it opens the
      # game straight away, with Heroic hidden.
      "custom/fortnite" = lib.mkIf hasFortnite {
        format = i.fortnite;
        tooltip-format = "Fortnite";
        on-click = "hyprctl dispatch exec fortnite";
      };

      # Minecraft: a click opens the menu (see minecraftMenu above). Waybar
      # waits on a menu action's output, so a launcher started directly froze
      # the whole bar until it quit; Hyprland starts it instead.
      "custom/minecraft" = {
        format = i.minecraft;
        tooltip-format = "Minecraft";
        menu = "on-click";
        menu-file = "${minecraftMenu}";
        menu-actions = {
          diosesmon = "hyprctl dispatch exec ${diosesmon}/bin/diosesmon";
          launcher = "hyprctl dispatch exec prismlauncher";
        };
      };

      # Steam while it runs. Apps without an icon here (by id, tooltip or
      # title) stay out of the bar.
      tray = {
        icon-size = 22; # the other icons' size
        icons.steam = icons.svg "gamepad";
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
        format-wifi = "${i.wifi} {signalStrength}%";
        format-ethernet = i.ethernet;
        format-disconnected = i.wifi-off;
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
        format-charging = "${i.bolt} {capacity}%";
        format-plugged = "${i.bolt} {capacity}%";
        format-icons = [ i.battery-1 i.battery-2 i.battery-3 i.battery-4 ];
      };

      pulseaudio = {
        format = "{icon} {volume}%";
        format-muted = "${i.volume-off} {volume}%";
        format-icons = {
          headphone = i.headphones;
          headset = i.headset;
          default = [ i.volume-0 i.volume-1 i.volume-2 ];
        };
        tooltip = false;
        on-click = "audio-popup";
        on-click-right = "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle";
        scroll-step = 5;
      };

    };

    style = ''
      * {
        all: unset;
        font-family: "${sansFont}", "${icons.family}";
        font-size: 16px;
        font-weight: 500;
      }

      window#waybar {
        background: transparent;
        color: #f2f2f5;
      }

      /* TPCloud's glass over Hyprland's blur: one flat tone and one thin edge.
         No shadow, so the blur stays inside the rounded edges. */
      #custom-clock,
      #machine,
      #custom-media,
      #workspaces,
      #custom-recording,
      #games,
      #controls {
        background: rgba(40, 40, 44, 0.58);
        border: 1px solid rgba(255, 255, 255, 0.12);
        border-radius: 999px;
        padding: 4px;
        margin-left: 8px;
      }

      #custom-clock {
        margin-left: 0;
        padding: 10px 18px 10px 14px;
        font-weight: 600;
      }

      #custom-media {
        padding: 10px 18px 10px 14px;
      }

      #custom-recording {
        padding: 10px 11px;
        color: ${c.withHashtag.base08};
      }

      /* The buttons inside an island. */
      #custom-temps,
      #custom-leds,
      #custom-minecraft,
      #custom-fortnite,
      #custom-bluetooth,
      #custom-language,
      #network,
      #battery,
      #pulseaudio,
      #workspaces button {
        padding: 6px 12px;
        border-radius: 999px;
        transition: background 150ms ease, color 150ms ease;
      }

      #custom-leds,
      #custom-minecraft,
      #custom-fortnite,
      #custom-bluetooth {
        padding: 6px 8px;
      }

      #tray image {
        padding: 0 8px;
      }

      /* None in the games island: Minecraft's and the tray apps' menus are GTK
         popups, and closing one by clicking elsewhere never tells the bar the
         pointer left, so the highlight stayed on. */
      #custom-leds:hover,
      #custom-bluetooth:hover,
      #custom-language:hover,
      #pulseaudio:hover,
      #workspaces button:hover {
        background: rgba(255, 255, 255, 0.10);
      }

      #custom-clock:hover,
      #custom-media:hover {
        background: rgba(58, 58, 63, 0.62);
      }

      #workspaces button {
        padding: 6px 14px;
      }

      /* Workspaces without windows, and whatever is off. */
      #workspaces button.empty,
      #custom-leds.off,
      #custom-bluetooth.off,
      #pulseaudio.muted,
      #custom-media.paused {
        color: #a2a2aa;
      }

      #workspaces button.active,
      #workspaces button.active:hover {
        padding: 6px 18px;
        color: #11151b;
        font-weight: 600;
        background: ${c.withHashtag.base0D};
      }

      #workspaces button.urgent,
      #custom-bluetooth.connected {
        color: ${c.withHashtag.base0D};
      }

      #custom-temps.warm,
      #battery.warning {
        color: ${c.withHashtag.base09};
      }

      #custom-temps.hot,
      #battery.critical {
        color: ${c.withHashtag.base08};
      }

      /* The popups' glass (eww.nix); Hyprland blurs these with "blurpopups". */
      tooltip,
      menu {
        background: rgba(56, 56, 60, 0.25);
        border: 1px solid rgba(255, 255, 255, 0.12);
        border-radius: 14px;
      }

      tooltip {
        padding: 8px 14px;
      }

      tooltip label {
        color: #f2f2f5;
        font-size: 13px;
      }

      menu {
        border-radius: 18px;
        padding: 6px;
      }

      menu separator {
        background: rgba(255, 255, 255, 0.12);
        min-height: 1px;
        margin: 5px 12px;
      }

      menu menuitem {
        padding: 8px 14px;
        border-radius: 12px;
        color: #f2f2f5;
        transition: background 150ms ease;
      }

      menu menuitem label {
        font-size: 14px;
      }

      menu menuitem:hover {
        background: rgba(255, 255, 255, 0.10);
      }

      menu menuitem:disabled label {
        color: #b6b6be;
      }
    '';
  };
}
