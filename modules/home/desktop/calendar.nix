{ config, lib, pkgs, ... }:
let
  i = config.dotfiles.icons.glyph;
  width = 320;

  # calendar-month prev|next|today: changes the month the popup shows. Always
  # six weeks from Monday, so the popup keeps its size from month to month.
  month = pkgs.writeShellApplication {
    name = "calendar-month";
    runtimeInputs = with pkgs; [ coreutils eww jq ];
    text = ''
      offset=$(eww get calendar_offset 2>/dev/null || echo 0)
      case "''${1:-today}" in
        prev | up) offset=$((offset - 1)) ;;
        next | down) offset=$((offset + 1)) ;;
        *) offset=0 ;;
      esac
      if [ "$(cat "$XDG_RUNTIME_DIR/system-language" 2>/dev/null)" = en ]; then
        lang=en; export LC_TIME=en_US.UTF-8
      else
        lang=es; export LC_TIME=es_ES.UTF-8
      fi
      first=$(date -d "$(date +%Y-%m-01) $offset month" +%F)
      title=$(date -d "$first" "+%B %Y")
      json=$(jq -cn --arg lang "$lang" --arg title "''${title^}" --arg first "$first" --arg today "$(date +%F)" '
        ($first + "T00:00:00Z" | fromdate) as $start
        | ($start - (($start | gmtime | .[6]) + 6) % 7 * 86400) as $monday
        | {
            $lang, $title,
            names: (if $lang == "en" then ["M","T","W","T","F","S","S"] else ["L","M","X","J","V","S","D"] end),
            weeks: [range(6) as $week | [range(7) as $day
              | ($monday + ($week * 7 + $day) * 86400 | todate[0:10]) as $date
              | {
                  number: ($date[8:10] | tonumber),
                  class: (if $date == $today then "today"
                    elif $date[0:7] != $first[0:7] then "other" else "" end)
                }]]
          }')
      eww update calendar_offset="$offset" calendar="$json"
    '';
  };

  # Click the clock: open the popup on this month, or close it if it's already
  # open. Like the others, a clear window behind it closes it on a click
  # anywhere else; opening one popup closes the rest.
  popup = pkgs.writeShellApplication {
    name = "calendar-popup";
    runtimeInputs = with pkgs; [ eww gnugrep ];
    text = ''
      if [ "''${1:-}" = close ] || eww active-windows 2>/dev/null | grep -q '^calendar:'; then
        eww close calendar calendar-closer >/dev/null 2>&1 || true
        exit 0
      fi
      eww-popup close-others calendar
      ${month}/bin/calendar-month today
      eww-popup open calendar ${toString width}
    '';
  };
in {
  # The clock is in waybar.nix.
  home.packages = [ popup ];

  xdg.configFile."eww/eww.yuck".text = lib.mkAfter ''

    ; Months away from the current one.
    (defvar calendar_offset 0)
    (defvar calendar "{\"lang\":\"es\",\"title\":\"\",\"names\":[],\"weeks\":[]}")

    (defwindow calendar
      :geometry (geometry :x "0px" :y "6px" :width "${toString width}px" :anchor "top left")
      :stacking "overlay"
      :namespace "eww-calendar"
      :exclusive false
      :focusable false
      (calendar-month))

    (defwindow calendar-closer
      :geometry (geometry :x "0px" :y "-100px" :width "100%" :height "200%" :anchor "top left")
      :stacking "overlay"
      :namespace "eww-closer"
      :exclusive false
      :focusable false
      (eventbox :onclick "${popup}/bin/calendar-popup close" (box)))

    ; Scrolling changes the month too.
    (defwidget calendar-month []
      (eventbox :onscroll "${month}/bin/calendar-month {}"
        (box :class "calendar" :orientation "v" :space-evenly false
          (box :class "calendar-top" :orientation "h" :space-evenly false :spacing 2
            (label :class "title" :xalign 0 :hexpand true :text {calendar.title})
            (button :class "pill calendar-today" :valign "center" :visible {calendar_offset != 0}
              :onclick "${month}/bin/calendar-month today" {calendar.lang == "en" ? "Today" : "Hoy"})
            (button :class "round" :valign "center" :onclick "${month}/bin/calendar-month prev" "${i.chevron-left}")
            (button :class "round" :valign "center" :onclick "${month}/bin/calendar-month next" "${i.chevron-right}"))
          (box :class "calendar-names" :orientation "h" :space-evenly true
            (for name in {calendar.names} (label :text name)))
          (box :orientation "v" :space-evenly false :spacing 2
            (for week in {calendar.weeks}
              (box :orientation "h" :space-evenly true
                (for day in week
                  (label :class "calendar-day ''${day.class}" :halign "center" :text {day.number}))))))))
  '';

  xdg.configFile."eww/eww.scss".text = lib.mkAfter ''

    .calendar {
      @extend %popup-card;
    }

    .calendar-top {
      min-height: 32px;
      padding: 0 0 6px 11px;
    }

    .calendar-today {
      padding: 5px 12px;
      margin-right: 4px;
    }

    .calendar-names {
      font-size: 12px;
      font-weight: 600;
      color: $label-3;
      padding: 4px 0 6px;
    }

    .calendar-day {
      font-size: 14px;
      min-width: 34px;
      min-height: 34px;
      border-radius: 999px;
    }

    .calendar-day.other {
      color: rgba(255, 255, 255, 0.36);
    }

    .calendar-day.today {
      font-weight: 600;
      color: $on-accent;
      background-color: $accent;
    }
  '';

  wayland.windowManager.hyprland.settings.layerrule = [
    "blur, eww-calendar"
    "ignorealpha 0.2, eww-calendar"
  ];
}
