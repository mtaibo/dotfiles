{ config, lib, pkgs, ... }:
let
  c = config.lib.stylix.colors;
  # Same size and corners as the Bluetooth popup (bluetooth.nix).
  width = 380;
  # Icons built via JSON escapes so PUA Nerd Font glyphs never get stripped.
  volHigh = builtins.fromJSON ''"\udb81\udd7e"'';
  volMuted = builtins.fromJSON ''"\udb81\udf5f"'';

  # Everything the popup shows, as JSON, polled while it's open: the volume
  # of the output in use, active playback streams (per-app volume and mute),
  # and the outputs and inputs with the one in use marked. From `pw-dump`,
  # since `pactl -f json` breaks on accents ("Estéreo").
  info = pkgs.writeShellApplication {
    name = "audio-info";
    runtimeInputs = with pkgs; [ pipewire wireplumber coreutils gnugrep jq ];
    text = ''
      lang=$([ "$(cat "$XDG_RUNTIME_DIR/system-language" 2>/dev/null)" = en ] && echo en || echo es)
      vol=$(wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null || echo "Volume: 0")
      dump=$(pw-dump 2>/dev/null || echo '[]')

      # Resolve nicer app names from /proc/<pid>/cmdline for Wine/Proton, Java
      # (Minecraft) or Electron streams whose PipeWire application.name is generic.
      names='{}'
      while read -r pid; do
        [ -n "$pid" ] && [ -r "/proc/$pid/cmdline" ] || continue
        cmd=$(tr '\0' '\n' < "/proc/$pid/cmdline" 2>/dev/null || true)
        resolved=""
        if grep -qi 'cider' <<< "$cmd"; then
          resolved="Cider"
        elif grep -qiE 'minecraft|prismlauncher|lwjgl' <<< "$cmd"; then
          resolved="Minecraft"
        elif grep -qi 'vesktop' <<< "$cmd"; then
          resolved="Vesktop"
        elif grep -qi 'discord' <<< "$cmd"; then
          resolved="Discord"
        else
          exe=$(grep -iE '\.exe$' <<< "$cmd" \
            | grep -viE '(^|[/\\])(wine|wine64|wineserver|wine-preloader|wine64-preloader|explorer|services|winedevice|plugplay|svchost|rpcss|tabtip|conhost|start|steam|upc|ubisoftconnect)\.exe$' \
            | head -n1 || true)
          if [ -n "$exe" ]; then
            exe=''${exe##*\\}
            exe=''${exe##*/}
            resolved=''${exe%.*}
          fi
        fi
        if [ -n "$resolved" ]; then
          names=$(jq -cn --argjson m "$names" --arg k "$pid" --arg v "$resolved" '$m + {($k): $v}')
        fi
      done < <(jq -r '
        [.[] | select(.type == "PipeWire:Interface:Node"
          and .info.props."media.class"? == "Stream/Output/Audio"
          and (.info.props."stream.monitor"? != true))
        | (.info.props."application.process.id" // "") as $pid
        | (.info.props."application.name" // .info.props."node.name" // "") as $app
        | select($pid != "" and ($app | test("^(wine|wine64|proton|java|openal|alsoft|fmod|chromium|electron|alsa plug-in|pipewire alsa)"; "i")))
        | ($pid | tostring)] | unique[]
      ' <<< "$dump")

      jq -c --arg lang "$lang" --arg vol "$vol" --argjson names "$names" '
        (map(select(.props."metadata.name"? == "default")) | first.metadata // []
          | map({(.key): .value.name?}) | add // {}) as $default
        | def devices($class; $active): map(select(.type == "PipeWire:Interface:Node"
            and .info.props."media.class"? == $class)
            | {id, desc: (.info.props."node.description" // .info.props."node.name"),
               active: (.info.props."node.name" == $active)});
          def clean_app($p; $bin; $pid):
            ($names[$pid | tostring] // (
              ($p."application.name" // $p."node.description" // $p."node.name" // $bin // "App")
              | sub("^(ALSA plug-in|PipeWire ALSA) \\[(?<x>.+)\\]$"; "\(.x)"; "i")
              | sub("\\.(exe|x86_64|bin)$"; ""; "i")
            ));
          def generic_media:
            test("^$|^(audio ?stream|playback( stream)?|output|alsa playback|audio( callback)?|default|sound|stream|music|game|fmod.*|openal soft|cubeb.*)$"; "i");
          def app_icon($name; $bin; $raw; $role):
            ([$name, $bin, $raw] | join(" ") | ascii_downcase) as $s
            | ($role | ascii_downcase) as $r
            | if ($s | test("firefox")) then "\udb80\ude39"
              elif ($s | test("cider|spotify|music|rhythmbox|audacious")) or ($r == "music") then "\udb81\udf5a"
              elif ($s | test("discord|vesktop|webcord|teamspeak")) then "\udb81\ude6f"
              elif ($s | test("minecraft|lwjgl|prismlauncher")) then "\udb80\udf72"
              elif ($s | test("steam")) then "\udb81\udcd3"
              elif ($r == "game") or ($s | test("wine|proton|openal|fmod|\\.exe|\\.x86_64|game")) then "\udb80\ude97"
              elif ($s | test("mpv|vlc|obs|celluloid|video")) or ($r == "video") then "\udb81\udd67"
              elif ($s | test("chrom|brave|vivaldi|zen")) then "\udb81\udd9f"
              else "\udb81\udcc3" end;
          {
            $lang,
            volume: ($vol | capture("(?<v>[0-9.]+)").v | tonumber * 100 | round),
            muted: ($vol | test("MUTED")),
            apps: (map(select(.type == "PipeWire:Interface:Node"
              and .info.props."media.class"? == "Stream/Output/Audio"
              and (.info.props."stream.monitor"? != true))
              | (.info.props // {}) as $pr
              | ($pr."application.process.binary" // "") as $bin
              | ($pr."application.process.id" // "") as $pid
              | clean_app($pr; $bin; $pid) as $name
              | ($pr."media.name" // "") as $raw_media
              | (if ($raw_media | generic_media)
                    or (($raw_media | ascii_downcase) == ($name | ascii_downcase))
                    or (($raw_media | ascii_downcase) == (($pr."application.name" // "") | ascii_downcase))
                 then "" else $raw_media end) as $media
              | ((.info.params.Props // []) | map(select(has("channelVolumes") or has("volume") or has("mute"))) | first // {}) as $vp
              | (((($vp.channelVolumes // []) | if length > 0 then (add / length) else 1 end) * ($vp.volume // 1))
                 | if . < 0 then 0 else . end | cbrt * 100 | round
                 | if . > 100 then 100 else . end) as $v
              | {
                  id,
                  name: $name,
                  media: $media,
                  icon: app_icon($name; $bin; ($pr."application.name" // ""); ($pr."media.role" // "")),
                  volume: $v,
                  muted: ($vp.mute // false)
                })
              | sort_by((.name | ascii_downcase), .id)),
            outputs: devices("Audio/Sink"; $default."default.audio.sink"),
            inputs: devices("Audio/Source"; $default."default.audio.source")
          }' <<< "$dump"
    '';
  };

  # Toggle mute or switch default device, then refresh the popup immediately
  # instead of waiting for the next 1 s poll.
  ctl = pkgs.writeShellApplication {
    name = "audio-ctl";
    runtimeInputs = with pkgs; [ wireplumber eww ];
    text = ''
      case "''${1:-}" in
        mute)    wpctl set-mute "$2" toggle ;;
        default) wpctl set-default "$2" ;;
      esac
      eww poll audio >/dev/null 2>&1 || true
    '';
  };

  # Click the volume island: open the popup under the click (kept on screen,
  # since the island is at the right edge), or close it if it's already open.
  # Like the others, a clear window behind it closes it on a click anywhere
  # else; opening one popup closes the rest.
  popup = pkgs.writeShellApplication {
    name = "audio-popup";
    runtimeInputs = with pkgs; [ eww hyprland coreutils gnugrep jq ];
    text = ''
      close() { eww close audio audio-closer >/dev/null 2>&1 || true; eww update audio_open=false; }
      if [ "''${1:-}" = close ] || eww active-windows 2>/dev/null | grep -q '^audio:'; then
        close
        exit 0
      fi
      media-popup close
      bluetooth-popup close
      if command -v leds-popup >/dev/null; then leds-popup close; fi
      x=$(hyprctl cursorpos | cut -d, -f1)
      x=$(( x - ${toString (width / 2)} ))
      max=$(hyprctl -j monitors | jq '.[] | select(.focused) | (.x + .width / .scale - ${toString (width + 10)}) | floor')
      [ "$x" -le "$max" ] || x=$max
      [ "$x" -ge 10 ] || x=10
      eww update audio_open=true
      eww poll audio >/dev/null 2>&1 || true
      eww open audio-closer
      eww open audio --pos "''${x}x6"
    '';
  };
in {
  # The bar's island is in waybar.nix.
  home.packages = [ info ctl popup ];

  xdg.configFile."eww/eww.yuck".text = lib.mkAfter ''

    (defvar audio_open false)
    (defpoll audio :interval "1s" :run-while audio_open
      :initial "{\"lang\":\"es\",\"volume\":0,\"muted\":false,\"apps\":[],\"outputs\":[],\"inputs\":[]}"
      "${info}/bin/audio-info")

    (defwindow audio
      :monitor 0
      :geometry (geometry :x "0px" :y "6px" :width "${toString width}px" :anchor "top left")
      :stacking "overlay"
      :namespace "eww-audio"
      :exclusive false
      :focusable false
      (audio))

    (defwindow audio-closer
      :monitor 0
      :geometry (geometry :x "0px" :y "-100px" :width "100%" :height "200%" :anchor "top left")
      :stacking "overlay"
      :namespace "eww-closer"
      :exclusive false
      :focusable false
      (eventbox :onclick "${popup}/bin/audio-popup close" (box)))

    (defwidget audio-device [dev]
      (button :class "audio-device ''${dev.active ? "active" : ""}"
        :onclick "${ctl}/bin/audio-ctl default ''${dev.id}"
        (label :xalign 0 :text {dev.desc} :limit-width 34 :show-truncated true)))

    (defwidget audio-app [app]
      (box :class "audio-app ''${app.muted ? "muted" : ""}" :orientation "v" :space-evenly false :spacing 4
        (box :class "audio-app-head" :orientation "h" :space-evenly false :spacing 8
          (label :class "audio-app-icon" :valign "start" :text {app.icon})
          (box :orientation "v" :space-evenly false :hexpand true :spacing 1
            (label :class "audio-app-name" :xalign 0 :text {app.name} :limit-width 32 :show-truncated true)
            (label :class "audio-app-media" :xalign 0 :visible {app.media != ""}
              :text {app.media} :limit-width 38 :show-truncated true)))
        (box :class "audio-app-row" :orientation "h" :space-evenly false :spacing 8
          (button :class "audio-app-mute" :onclick "${ctl}/bin/audio-ctl mute ''${app.id}"
            (label :text {app.muted ? "${volMuted}" : "${volHigh}"}))
          (scale :class "audio-slider audio-app-slider" :hexpand true :min 0 :max 101 :round-digits 0
            :value {app.volume}
            :onchange "${pkgs.wireplumber}/bin/wpctl set-volume -l 1 ''${app.id} {}%")
          (label :class "audio-app-percent" :xalign 1 :text "''${app.volume}%"))))

    (defwidget audio []
      (box :class "audio" :orientation "v" :space-evenly false :spacing 8
        (box :class "audio-volume ''${audio.muted ? "muted" : ""}" :orientation "h" :space-evenly false :spacing 10
          (button :class "audio-mute" :onclick "${ctl}/bin/audio-ctl mute @DEFAULT_AUDIO_SINK@"
            (label :text {audio.muted ? "${volMuted}" : "${volHigh}"}))
          (scale :class "audio-slider" :hexpand true :min 0 :max 101 :round-digits 0
            :value {audio.volume}
            :onchange "${pkgs.wireplumber}/bin/wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ {}%")
          (label :class "audio-percent" :xalign 1 :text "''${audio.volume}%"))
        (box :class "audio-apps" :orientation "v" :space-evenly false :spacing 6
          :visible {arraylength(audio.apps) > 0}
          (label :class "audio-section" :xalign 0 :text {audio.lang == "en" ? "Applications" : "Aplicaciones"})
          (box :orientation "v" :space-evenly false :spacing 6
            (for app in {audio.apps} (audio-app :app app))))
        (label :class "audio-section" :xalign 0 :text {audio.lang == "en" ? "Output" : "Salida"})
        (box :orientation "v" :space-evenly false :spacing 6
          (for dev in {audio.outputs} (audio-device :dev dev)))
        (label :class "audio-section" :xalign 0 :text {audio.lang == "en" ? "Input" : "Entrada"})
        (box :orientation "v" :space-evenly false :spacing 6
          (for dev in {audio.inputs} (audio-device :dev dev)))))
  '';

  xdg.configFile."eww/eww.scss".text = lib.mkAfter ''

    // The volume popup: unified frosted-glass card with a capsule slider,
    // per-application stream mixers and pill device selectors.
    .audio {
      background-image: linear-gradient(
        180deg,
        rgba(56, 56, 62, 0.62) 0%,
        rgba(${c."base00-rgb-r"}, ${c."base00-rgb-g"}, ${c."base00-rgb-b"}, 0.54) 100%
      );
      border: 1px solid rgba(255, 255, 255, 0.16);
      border-top-color: rgba(255, 255, 255, 0.26);
      border-radius: 22px;
      box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.16);
      padding: 16px 18px;
      color: rgba(242, 242, 247, 0.94);
    }

    .audio-volume {
      background-color: rgba(255, 255, 255, 0.08);
      border: 1px solid rgba(255, 255, 255, 0.10);
      border-radius: 999px;
      padding: 6px 14px 6px 8px;
    }

    .audio-mute {
      font-size: 18px;
      min-width: 32px;
      min-height: 32px;
      border-radius: 999px;
      color: $accent;
      transition: background-color 130ms ease;
    }

    .audio-mute:hover {
      background-color: rgba(255, 255, 255, 0.12);
    }

    .audio-volume.muted .audio-mute {
      color: ${c.withHashtag.base08};
    }

    .audio-volume.muted .audio-slider highlight {
      background-color: rgba(190, 190, 200, 0.35);
    }

    .audio-volume.muted .audio-percent {
      color: rgba(190, 190, 200, 0.50);
    }

    .audio-slider trough {
      min-height: 6px;
      border-radius: 999px;
      background-color: rgba(255, 255, 255, 0.16);
    }

    .audio-slider highlight {
      border-radius: 999px;
      background-color: $accent;
    }

    .audio-slider slider {
      min-width: 16px;
      min-height: 16px;
      margin: -5px;
      border-radius: 999px;
      background-color: #ffffff;
      box-shadow: 0 1px 4px rgba(0, 0, 0, 0.40);
    }

    .audio-percent {
      font-size: 13px;
      font-weight: 600;
      min-width: 40px;
      color: rgba(235, 235, 242, 0.85);
    }

    .audio-section {
      font-size: 12px;
      font-weight: 600;
      color: rgba(190, 190, 200, 0.72);
      padding: 6px 6px 0;
    }

    .audio-app {
      background-color: rgba(255, 255, 255, 0.06);
      border: 1px solid rgba(255, 255, 255, 0.09);
      border-radius: 16px;
      padding: 8px 12px 6px 10px;
      transition: background-color 130ms ease, border-color 130ms ease;
    }

    .audio-app:hover {
      background-color: rgba(255, 255, 255, 0.09);
      border-color: rgba(255, 255, 255, 0.14);
    }

    .audio-app-head {
      padding: 0 2px;
    }

    .audio-app-icon {
      font-size: 16px;
      min-width: 18px;
      margin-top: 1px;
      color: $accent;
    }

    .audio-app-name {
      font-size: 13px;
      font-weight: 600;
      color: #f2f2f7;
    }

    .audio-app-media {
      font-size: 11px;
      font-weight: 500;
      color: rgba(190, 190, 200, 0.68);
    }

    .audio-app-mute {
      font-size: 15px;
      min-width: 26px;
      min-height: 26px;
      border-radius: 999px;
      color: rgba(235, 235, 242, 0.86);
      transition: background-color 130ms ease, color 130ms ease;
    }

    .audio-app-mute:hover {
      background-color: rgba(255, 255, 255, 0.12);
      color: #ffffff;
    }

    .audio-app-slider trough {
      min-height: 5px;
    }

    .audio-app-slider slider {
      min-width: 14px;
      min-height: 14px;
      margin: -4px;
    }

    .audio-app-percent {
      font-size: 12px;
      font-weight: 600;
      min-width: 36px;
      color: rgba(235, 235, 242, 0.80);
    }

    .audio-app.muted .audio-app-mute {
      color: ${c.withHashtag.base08};
    }

    .audio-app.muted .audio-app-icon {
      color: rgba(190, 190, 200, 0.45);
    }

    .audio-app.muted .audio-app-name {
      color: rgba(190, 190, 200, 0.65);
    }

    .audio-app.muted .audio-app-percent {
      color: rgba(190, 190, 200, 0.45);
    }

    .audio-app.muted .audio-app-slider highlight {
      background-color: rgba(190, 190, 200, 0.35);
    }

    .audio-device {
      padding: 8px 14px;
      border-radius: 999px;
      font-size: 13px;
      font-weight: 500;
      color: rgba(242, 242, 247, 0.92);
      transition: background-color 130ms ease, color 130ms ease;
    }

    .audio-device:hover {
      background-color: rgba(255, 255, 255, 0.10);
    }

    .audio-device.active {
      color: #161618;
      font-weight: 600;
      background-color: $accent;
      box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.35);
    }
  '';

  wayland.windowManager.hyprland.settings.layerrule = [
    "blur, eww-audio"
    "ignorealpha 0.2, eww-audio"
  ];
}
