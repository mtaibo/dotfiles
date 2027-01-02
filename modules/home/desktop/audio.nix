{ config, lib, pkgs, ... }:
let
  i = config.dotfiles.icons.glyph;
  # Same size and corners as the Bluetooth popup (bluetooth.nix).
  width = 380;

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
               icon: (if $class == "Audio/Source" then "${i.mic}"
                 elif (.info.props."node.name" // "" | test("^bluez")) then "${i.headphones}"
                 elif (.info.props."node.name" // "" | test("hdmi")) then "${i.desktop}"
                 else "${i.speaker}" end),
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
            | if ($s | test("firefox")) then "${i.globe}"
              elif ($s | test("cider|spotify|music|rhythmbox|audacious")) or ($r == "music") then "${i.music}"
              elif ($s | test("discord|vesktop|webcord|teamspeak")) then "${i.chat}"
              elif ($s | test("minecraft|lwjgl|prismlauncher")) then "${i.minecraft}"
              elif ($s | test("steam")) then "${i.gamepad}"
              elif ($r == "game") or ($s | test("wine|proton|openal|fmod|\\.exe|\\.x86_64|game")) then "${i.gamepad}"
              elif ($s | test("mpv|vlc|obs|celluloid|video")) or ($r == "video") then "${i.film}"
              elif ($s | test("chrom|brave|vivaldi|zen")) then "${i.globe}"
              else "${i.volume-2}" end;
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
    runtimeInputs = with pkgs; [ eww gnugrep ];
    text = ''
      close() { eww close audio audio-closer >/dev/null 2>&1 || true; eww update audio_open=false; }
      if [ "''${1:-}" = close ] || eww active-windows 2>/dev/null | grep -q '^audio:'; then
        close
        exit 0
      fi
      eww-popup close-others audio
      eww update audio_open=true
      eww poll audio >/dev/null 2>&1 || true
      eww-popup open audio ${toString width}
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
      :geometry (geometry :x "0px" :y "6px" :width "${toString width}px" :anchor "top left")
      :stacking "overlay"
      :namespace "eww-audio"
      :exclusive false
      :focusable false
      (audio))

    (defwindow audio-closer
      :geometry (geometry :x "0px" :y "-100px" :width "100%" :height "200%" :anchor "top left")
      :stacking "overlay"
      :namespace "eww-closer"
      :exclusive false
      :focusable false
      (eventbox :onclick "${popup}/bin/audio-popup close" (box)))

    (defwidget audio-device [dev]
      (button :class "row ''${dev.active ? "active" : ""}"
        :onclick "${ctl}/bin/audio-ctl default ''${dev.id}"
        (box :orientation "h" :space-evenly false :spacing 12
          (label :class "row-icon" :text {dev.icon})
          (label :class "row-name" :xalign 0 :hexpand true :text {dev.desc} :limit-width 32 :show-truncated true)
          (label :class "audio-check" :visible {dev.active} :text "${i.checkmark}"))))

    ; A mute button, a slider and the percentage: the whole volume or an app's.
    (defwidget audio-volume [id volume muted]
      (box :class "audio-volume ''${muted ? "muted" : ""}" :orientation "h" :space-evenly false :spacing 8
        (button :class "round audio-mute" :onclick "${ctl}/bin/audio-ctl mute ''${id}"
          {muted ? "${i.volume-off}" : "${i.volume-2}"})
        (scale :class "slider" :hexpand true :min 0 :max 101 :round-digits 0
          :value volume
          :onchange "${pkgs.wireplumber}/bin/wpctl set-volume -l 1 ''${id} {}%")
        (label :class "audio-percent" :xalign 1 :text "''${volume}%")))

    (defwidget audio-app [app]
      (box :class "audio-app" :orientation "v" :space-evenly false
        (box :orientation "h" :space-evenly false :spacing 12
          (label :class "row-icon" :text {app.icon})
          (box :orientation "v" :space-evenly false :hexpand true :valign "center"
            (label :class "row-name" :xalign 0 :text {app.name} :limit-width 32 :show-truncated true)
            (label :class "row-sub" :xalign 0 :visible {app.media != ""}
              :text {app.media} :limit-width 40 :show-truncated true)))
        (audio-volume :id {app.id} :volume {app.volume} :muted {app.muted})))

    (defwidget audio []
      (box :class "audio" :orientation "v" :space-evenly false
        (audio-volume :id "@DEFAULT_AUDIO_SINK@" :volume {audio.volume} :muted {audio.muted})
        (box :orientation "v" :space-evenly false :visible {arraylength(audio.apps) > 0}
          (label :class "section" :xalign 0 :text {audio.lang == "en" ? "Applications" : "Aplicaciones"})
          (for app in {audio.apps} (audio-app :app app)))
        (label :class "section" :xalign 0 :text {audio.lang == "en" ? "Output" : "Salida"})
        (box :orientation "v" :space-evenly false :spacing 2
          (for dev in {audio.outputs} (audio-device :dev dev)))
        (label :class "section" :xalign 0 :text {audio.lang == "en" ? "Input" : "Entrada"})
        (box :orientation "v" :space-evenly false :spacing 2
          (for dev in {audio.inputs} (audio-device :dev dev)))))
  '';

  xdg.configFile."eww/eww.scss".text = lib.mkAfter ''

    .audio {
      @extend %popup-card;
    }

    .audio-volume {
      padding: 0 10px 0 2px;
    }

    .audio-mute {
      font-size: 15px;
      color: $label;
    }

    .audio-percent {
      font-size: 13px;
      min-width: 42px;
      color: $label-2;
    }

    .audio-volume.muted .audio-mute,
    .audio-volume.muted .audio-percent {
      color: $label-3;
    }

    .audio-app {
      padding: 6px 0 4px;
    }

    .audio-app .row-icon {
      margin-left: 10px;
    }

    .audio-check {
      font-size: 13px;
      color: $accent;
    }
  '';

  wayland.windowManager.hyprland.settings.layerrule = [
    "blur, eww-audio"
    "ignorealpha 0.2, eww-audio"
  ];
}
