{ config, lib, pkgs, ... }:
let
  c = config.lib.stylix.colors;
  inherit (config.dotfiles) icons;
  i = icons.glyph;
  width = 380;
  art = 84;

  # Written by the Cider launcher (see cider.nix).
  ciderToken = "${config.xdg.configHome}/cider/api-token";

  # What's playing, as JSON for the popup, polled while it's open. For Cider
  # everything comes from its local API: its MPRIS length grows with its
  # seamless transitions on (it counts what's buffered of the next song), and
  # after a skip its MPRIS metadata can stay empty. Other players go through
  # MPRIS, whose times are in microseconds. Artwork URLs are downloaded once
  # into a cache; chromium hands a local file.
  info = pkgs.writeShellApplication {
    name = "media-info";
    runtimeInputs = with pkgs; [ playerctl jq curl coreutils ];
    text = ''
      if ! status=$(playerctl status 2>/dev/null); then
        echo '{"status":"None","title":"","artist":"","art":"","pos":"0:00","len":"0:00","percent":0,"url":""}'
        exit 0
      fi

      # Fields are split on the unit separator: unlike tabs, empty ones
      # don't collapse and shift the rest.
      sep=$'\x1f'
      url=""
      if [ "$(playerctl metadata --format '{{ playerName }}' 2>/dev/null)" = chromium ] \
        && [ -s ${ciderToken} ] \
        && now=$(curl -sf -m 1 -H "apptoken: $(cat ${ciderToken})" \
          http://127.0.0.1:10767/api/v1/playback/now-playing) \
        && fields=$(jq -er --arg sep "$sep" '.info | select(.name != null) | [
            .name, (.artistName // ""), (.artwork.url // ""),
            ((.durationInMillis // 0) / 1000 | floor), ((.currentPlaybackTime // 0) | floor)
          ] | map(tostring) | join($sep)' <<< "$now"); then
        IFS=$sep read -r title artist art len pos <<< "$fields"
      else
        IFS=$sep read -r title artist art len pos url < <(playerctl metadata --format \
          "{{ title }}$sep{{ artist }}$sep{{ mpris:artUrl }}$sep{{ mpris:length }}$sep{{ position }}$sep{{ xesam:url }}" \
          2>/dev/null) || true
        len=$(( ''${len:-0} / 1000000 )); pos=$(( ''${pos:-0} / 1000000 ))
      fi
      # Players without a track report the largest possible length.
      [ "''${len:-0}" -lt 86400 ] || len=0

      case "''${art:-}" in
        file://*) art=''${art#file://} ;;
        http*)
          cache=''${XDG_CACHE_HOME:-$HOME/.cache}/media-art
          mkdir -p "$cache"
          file="$cache/$(printf '%s' "$art" | md5sum | cut -c1-16)"
          [ -s "$file" ] || curl -sfL "$art" -o "$file" || true
          art=$file ;;
        *) art="" ;;
      esac

      mmss() { printf '%d:%02d' $(( $1 / 60 )) $(( $1 % 60 )); }
      jq -cn --arg status "$status" --arg title "''${title:-}" --arg artist "''${artist:-}" \
        --arg art "$art" --arg pos "$(mmss "''${pos:-0}")" --arg len "$(mmss "''${len:-0}")" \
        --arg url "''${url:-}" \
        --argjson percent "$(( ''${len:-0} > 0 ? ''${pos:-0} * 100 / len : 0 ))" \
        '{$status, $title, $artist, $art, $pos, $len, $percent, $url}'
    '';
  };

  # Shared helper for every Eww popup (media, audio, bluetooth, leds, calendar): closes
  # all other popups, centres the window under the cursor on the focused monitor
  # and clamps it inside both edges of that monitor.
  ewwPopup = pkgs.writeShellApplication {
    name = "eww-popup";
    runtimeInputs = with pkgs; [ eww hyprland coreutils jq ];
    text = ''
      cmd=''${1:-}
      name=''${2:-}
      case "$cmd" in
        close-others)
          for p in media audio bluetooth leds calendar; do
            [ "$p" = "$name" ] && continue
            if command -v "''${p}-popup" >/dev/null; then "''${p}-popup" close; fi
          done
          ;;
        open)
          w=''${3:-380}
          read -r mon_id mon_x mon_w < <(
            hyprctl -j monitors | jq -r '.[] | select(.focused) | "\(.id) \(.x) \(.width / .scale | floor)"'
          )
          cx=$(hyprctl cursorpos | cut -d, -f1)
          x=$(( cx - mon_x - w / 2 ))
          max=$(( mon_w - w - 10 ))
          [ "$x" -le "$max" ] || x=$max
          [ "$x" -ge 10 ] || x=10
          eww open --screen "$mon_id" "''${name}-closer"
          eww open --screen "$mon_id" "$name" --pos "''${x}x6"
          ;;
        *) echo "usage: eww-popup close-others NAME | open NAME WIDTH" >&2; exit 2 ;;
      esac
    '';
  };

  popup = pkgs.writeShellApplication {
    name = "media-popup";
    runtimeInputs = with pkgs; [ eww gnugrep ewwPopup ];
    text = ''
      close() { eww close media media-closer >/dev/null 2>&1 || true; eww update media_open=false; }
      if [ "''${1:-}" = close ] || eww active-windows 2>/dev/null | grep -q '^media:'; then
        close
        exit 0
      fi
      eww-popup close-others media
      eww update media_open=true
      eww-popup open media ${toString width}
    '';
  };
in {
  home.packages = [ pkgs.eww ewwPopup popup info ];

  xdg.configFile."eww/eww.yuck".text = ''
    ; The top of the Bluetooth and LED popups: a round icon, the name, what's
    ; going on and a switch.
    (defwidget popup-header [icon title sub on onclick ?tint]
      (box :class "header" :orientation "h" :space-evenly false :spacing 12
        (label :class "badge ''${on ? "on" : ""}" :valign "center" :text icon :style "''${tint ?: ""}")
        (box :orientation "v" :space-evenly false :hexpand true :valign "center"
          (label :class "title" :xalign 0 :text title)
          (label :class "sub" :xalign 0 :text sub))
        (button :class "switch ''${on ? "on" : ""}" :valign "center" :onclick onclick
          (box :class "knob" :halign {on ? "end" : "start"}))))

    (defvar media_open false)
    (defpoll media :interval "1s" :run-while media_open :initial "{}"
      "${info}/bin/media-info")
    ; es or en, the system language (language.nix).
    (defpoll lang :interval "2s" :run-while media_open :initial "es"
      "[ \"$(cat \"$XDG_RUNTIME_DIR/system-language\" 2>/dev/null)\" = en ] && echo en || echo es")

    (defwindow media
      :geometry (geometry :x "0px" :y "6px" :width "${toString width}px" :anchor "top left")
      :stacking "overlay"
      :namespace "eww-media"
      :exclusive false
      :focusable false
      (media))

    ; Covers the whole screen, the bar included: layer surfaces start below
    ; the bar's reserved space, so it starts well above the top edge.
    (defwindow media-closer
      :geometry (geometry :x "0px" :y "-100px" :width "100%" :height "200%" :anchor "top left")
      :stacking "overlay"
      :namespace "eww-closer"
      :exclusive false
      :focusable false
      (eventbox :onclick "${popup}/bin/media-popup close" (box)))

    (defwidget media []
      (box :class "media" :orientation "v" :space-evenly false :spacing 12
        (box :orientation "h" :space-evenly false :spacing 16
          (box :class "art ''${media.art == "" ? "empty" : ""}" :valign "center"
            :width ${toString art} :height ${toString art}
            :style "''${media.art == "" ? "" : "background-image: url('" + media.art + "');"}"
            (label :class "art-icon" :visible {media.art == ""} :text "${i.music}"))
          (box :orientation "v" :space-evenly false :spacing 2 :valign "center" :hexpand true
            (label :class "title" :xalign 0 :text {media.status == "None" ? (lang == "en" ? "Nothing playing" : "Nada sonando") : media.title}
              :limit-width 28 :show-truncated true)
            (label :class "sub" :xalign 0 :text {media.artist ?: ""} :limit-width 32
              :show-truncated true :visible {(media.artist ?: "") != ""})
            (box :class "controls" :halign "start" :space-evenly false :spacing 18
              (button :onclick "${pkgs.playerctl}/bin/playerctl previous" "${i.previous}")
              (button :class "play" :onclick "${pkgs.playerctl}/bin/playerctl play-pause"
                {media.status == "Playing" ? "${i.pause}" : "${i.play}"})
              (button :onclick "${pkgs.playerctl}/bin/playerctl next" "${i.next}"))))
        (box :orientation "v" :space-evenly false :spacing 6
          (progress :class "progress" :value {media.percent ?: 0} :orientation "h")
          (box :class "times"
            (label :class "time" :halign "start" :text {media.pos ?: "0:00"})
            (label :class "time" :halign "end" :text {media.len ?: "0:00"})))))
  '';

  # TPCloud's look (its web/ui/styles.css, see-through), shared by every popup:
  # flat glass, one thin edge, soft fills and a single blue.
  xdg.configFile."eww/eww.scss".text = ''
    $accent: ${c.withHashtag.base0D};
    $on-accent: #11151b;
    $red: ${c.withHashtag.base08};
    $label: #f2f2f5;
    $label-2: #cfcfd5;
    $label-3: #b6b6be;
    $rim: rgba(255, 255, 255, 0.12);
    $fill: rgba(255, 255, 255, 0.10);
    $hover: rgba(255, 255, 255, 0.07);

    * {
      all: unset;
      font-family: "${config.stylix.fonts.sansSerif.name}", "${icons.family}";
      font-weight: 500;
    }

    // Both windows are clear; only the popup's box is painted.
    window {
      background-color: transparent;
    }

    // A light veil: Hyprland's blur already darkens what's behind by almost half.
    %popup-card {
      background-color: rgba(56, 56, 60, 0.25);
      border: 1px solid $rim;
      border-radius: 22px;
      padding: 14px;
      color: $label;
    }

    .header {
      padding: 2px 6px 4px 4px;
    }

    .badge {
      font-size: 17px;
      min-width: 40px;
      min-height: 40px;
      border-radius: 999px;
      color: $label-3;
      background-color: $fill;
    }

    .badge.on {
      color: $accent;
    }

    .title {
      font-size: 16px;
      font-weight: 600;
      color: $label;
    }

    .sub {
      font-size: 13px;
      color: $label-2;
    }

    .section {
      font-size: 13px;
      font-weight: 600;
      color: $label-3;
      padding: 10px 10px 4px;
    }

    // A line of a list: an icon, a name with its state below, and maybe a
    // round button at the end.
    .row {
      padding: 8px 10px;
      border-radius: 12px;
      transition: background-color 150ms ease;
    }

    .row:hover {
      background-color: $hover;
    }

    .row.active {
      background-color: $fill;
    }

    .row-icon {
      font-size: 16px;
      min-width: 24px;
      color: $label-3;
    }

    .active .row-icon {
      color: $accent;
    }

    .row-name {
      font-size: 14px;
      color: $label;
    }

    .row-sub {
      font-size: 12px;
      color: $label-3;
    }

    .round {
      font-size: 13px;
      min-width: 32px;
      min-height: 32px;
      border-radius: 999px;
      color: $label-3;
      transition: background-color 150ms ease, color 150ms ease;
    }

    .round:hover {
      color: $label;
      background-color: $fill;
    }

    .pill {
      font-size: 13px;
      padding: 7px 14px;
      border-radius: 999px;
      color: $label;
      background-color: $fill;
      transition: background-color 150ms ease;
    }

    .pill:hover {
      background-color: rgba(255, 255, 255, 0.16);
    }

    .switch {
      min-width: 40px;
      min-height: 20px;
      padding: 3px;
      border-radius: 999px;
      background-color: rgba(255, 255, 255, 0.16);
      transition: background-color 150ms ease;
    }

    .switch.on {
      background-color: $accent;
    }

    .switch .knob {
      min-width: 20px;
      min-height: 20px;
      border-radius: 999px;
      background-color: #ffffff;
    }

    .slider trough {
      min-height: 6px;
      border-radius: 999px;
      background-color: rgba(255, 255, 255, 0.14);
    }

    .slider highlight {
      border-radius: 999px;
      background-color: $accent;
    }

    .slider slider {
      min-width: 16px;
      min-height: 16px;
      margin: -5px;
      border-radius: 999px;
      background-color: #ffffff;
    }

    .muted .slider highlight {
      background-color: $label-3;
    }

    .media {
      @extend %popup-card;
      padding: 16px 18px 14px 16px;
    }

    .art {
      border-radius: 12px;
      background-color: $fill;
      background-size: cover;
      background-position: center;
    }

    .art-icon {
      font-size: 26px;
      color: $label-3;
    }

    .controls {
      margin-top: 8px;
    }

    .controls button {
      font-size: 15px;
      min-width: 36px;
      min-height: 36px;
      border-radius: 999px;
      background-color: $fill;
      transition: background-color 150ms ease;
    }

    .controls button:hover {
      background-color: rgba(255, 255, 255, 0.16);
    }

    .controls .play,
    .controls .play:hover {
      color: $on-accent;
      background-color: $accent;
    }

    .progress trough,
    .progress progress {
      min-height: 5px;
      border-radius: 999px;
      background-color: rgba(255, 255, 255, 0.14);
    }

    .progress progress {
      background-color: $accent;
    }

    .time {
      font-size: 12px;
      color: $label-3;
    }
  '';

  # A running daemon makes the popup open instantly.
  systemd.user.services.eww = {
    Unit = {
      Description = "eww widgets daemon";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
      # It only finds the icons in the font it started with.
      X-Restart-Triggers = [ "${icons.font}" ];
    };
    Service = {
      ExecStart = "${pkgs.eww}/bin/eww daemon --no-daemonize";
      Restart = "on-failure";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  wayland.windowManager.hyprland.settings.layerrule = [
    "blur, eww-media"
    "ignorealpha 0.2, eww-media"
  ];
}
