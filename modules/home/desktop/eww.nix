{ config, lib, pkgs, ... }:
let
  c = config.lib.stylix.colors;
  rgb = name: "${c."${name}-rgb-r"}, ${c."${name}-rgb-g"}, ${c."${name}-rgb-b"}";
  dir = "${config.xdg.configHome}/eww";
  colors = "${dir}/colors.scss";
  width = 380;
  art = 84;
  defaultColors = pkgs.writeText "eww-colors.scss" ''
    $accent: ${c.withHashtag.base0D};
    $text: ${c.withHashtag.base05};
    $muted: ${c.withHashtag.base03};
  '';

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

  # Shared helper for every Eww popup (media, audio, bluetooth, leds): closes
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
          for p in media audio bluetooth leds; do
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
            (label :class "art-icon" :visible {media.art == ""} :text "󰝚"))
          (box :orientation "v" :space-evenly false :spacing 2 :valign "center" :hexpand true
            (label :class "title" :xalign 0 :text {media.status == "None" ? (lang == "en" ? "Nothing playing" : "Nada sonando") : media.title}
              :limit-width 28 :show-truncated true)
            (label :class "artist" :xalign 0 :text {media.artist ?: ""} :limit-width 32
              :show-truncated true :visible {(media.artist ?: "") != ""})
            (box :class "controls" :halign "start" :space-evenly false :spacing 18
              (button :onclick "${pkgs.playerctl}/bin/playerctl previous" "󰒮")
              (button :class "play" :onclick "${pkgs.playerctl}/bin/playerctl play-pause"
                {media.status == "Playing" ? "󰏤" : "󰐊"})
              (button :onclick "${pkgs.playerctl}/bin/playerctl next" "󰒭"))))
        (box :orientation "v" :space-evenly false :spacing 6
          (progress :class "progress" :value {media.percent ?: 0} :orientation "h")
          (box :class "times"
            (label :class "time" :halign "start" :text {media.pos ?: "0:00"})
            (label :class "time" :halign "end" :text {media.len ?: "0:00"})))))
  '';

  xdg.configFile."eww/eww.scss".text = ''
    @import "colors";

    * {
      all: unset;
      font-family: "${config.stylix.fonts.sansSerif.name}", "JetBrainsMono Nerd Font Propo";
      font-weight: 500;
    }

    // Both windows are clear; only the popup's box is painted.
    window {
      background-color: transparent;
    }

    // Shared frosted-glass card matching the Waybar pills and wallpaper picker.
    %popup-card {
      background-image: linear-gradient(
        180deg,
        rgba(56, 56, 62, 0.62) 0%,
        rgba(${rgb "base00"}, 0.54) 100%
      );
      border: 1px solid rgba(255, 255, 255, 0.16);
      border-top-color: rgba(255, 255, 255, 0.26);
      border-radius: 22px;
      box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.16);
      padding: 16px 18px;
      color: rgba(242, 242, 247, 0.94);
    }

    .media {
      @extend %popup-card;
      padding: 16px 18px 14px 16px;
    }

    .art {
      border-radius: 14px;
      border: 1px solid rgba(255, 255, 255, 0.14);
      background-size: cover;
      background-position: center;
    }

    .art.empty {
      background-color: rgba(255, 255, 255, 0.08);
    }

    .art-icon {
      font-size: 30px;
      color: rgba(178, 178, 188, 0.72);
    }

    .title {
      font-size: 15px;
      font-weight: 600;
      color: #f2f2f7;
    }

    .artist {
      font-size: 13px;
      color: rgba(190, 190, 200, 0.78);
    }

    .controls {
      margin-top: 8px;
    }

    .controls button {
      font-size: 16px;
      min-width: 34px;
      min-height: 34px;
      border-radius: 999px;
      color: rgba(242, 242, 247, 0.92);
      background-color: rgba(255, 255, 255, 0.08);
      transition: background-color 130ms ease, color 130ms ease;
    }

    .controls button:hover {
      background-color: rgba(255, 255, 255, 0.16);
      color: #ffffff;
    }

    .controls .play {
      font-size: 18px;
      min-width: 38px;
      min-height: 38px;
      color: #161618;
      background-color: $accent;
      box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.35);
    }

    .controls .play:hover {
      background-color: $accent;
      color: #161618;
    }

    .progress trough {
      min-height: 5px;
      border-radius: 999px;
      background-color: rgba(255, 255, 255, 0.14);
    }

    .progress progress {
      min-height: 5px;
      border-radius: 999px;
      background-color: $accent;
    }

    .time {
      font-size: 11px;
      color: rgba(190, 190, 200, 0.75);
    }
  '';

  # The accent and greys come from the wallpaper (matugen, see wallpaper.nix);
  # Stylix's stand in until the first wallpaper is set.
  home.activation.ewwColorsDefault = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if ! grep -qs "^\$accent" ${colors}; then
      run mkdir -p ${dir}
      run install -m 644 ${defaultColors} ${colors}
    fi
  '';

  # A running daemon makes the popup open instantly.
  systemd.user.services.eww = {
    Unit = {
      Description = "eww widgets daemon";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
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
