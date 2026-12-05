{ config, lib, pkgs, osConfig ? null, ... }:
let
  c = config.lib.stylix.colors;
  # Same size and corners as the other popups (audio.nix, bluetooth.nix).
  radius = config.wayland.windowManager.hyprland.settings.decoration.rounding + 6;
  width = 380;

  # Only where the system drives the LEDs (motherboard.nix, which also gives
  # `rgb-set`).
  hasRgb = osConfig != null && osConfig.systemd.services ? rgb-color;
  rgbSet = "/run/current-system/sw/bin/rgb-set";
  accentCss = "${config.xdg.configHome}/waybar/matugen-colors.css";

  # `rgb-set` plus "accent" as a colour: the wallpaper's (wallpaper.nix).
  set = pkgs.writeShellApplication {
    name = "leds-set";
    runtimeInputs = with pkgs; [ gnugrep ];
    text = ''
      args=()
      for a in "$@"; do
        if [ "$a" = accent ]; then
          a=$(grep -o '@define-color accent #[0-9A-Fa-f]\{6\}' ${accentCss} | grep -o '[0-9A-Fa-f]\{6\}$')
        fi
        args+=("$a")
      done
      exec ${rgbSet} "''${args[@]}"
    '';
  };

  swatches = [ "FFFFFF" "FF0000" "FF5000" "FFB000" "00FF00" "00FFFF" "0000FF" "8000FF" "FF0080" ];

  # Click the LED island: open the popup under the click, or close it if
  # it's already open. Like the others, a clear window behind it closes it on
  # a click anywhere else; opening one popup closes the rest.
  popup = pkgs.writeShellApplication {
    name = "leds-popup";
    runtimeInputs = with pkgs; [ eww hyprland coreutils gnugrep ];
    text = ''
      close() { eww close leds leds-closer >/dev/null 2>&1 || true; eww update leds_open=false leds_edit=""; }
      if [ "''${1:-}" = close ] || eww active-windows 2>/dev/null | grep -q '^leds:'; then
        close
        exit 0
      fi
      media-popup close
      audio-popup close
      bluetooth-popup close
      x=$(hyprctl cursorpos | cut -d, -f1)
      x=$(( x - ${toString (width / 2)} ))
      [ "$x" -ge 10 ] || x=10
      eww update leds_open=true
      eww open leds-closer
      eww open leds --pos "''${x}x6"
    '';
  };
in lib.mkIf hasRgb {
  # The bar's island is in waybar.nix.
  home.packages = [ set popup ];

  xdg.configFile."eww/eww.yuck".text = lib.mkAfter ''

    (defvar leds_open false)
    ; The device whose own colour is being picked ("" for none).
    (defvar leds_edit "")
    (defpoll leds :interval "1s" :run-while leds_open
      :initial "{\"on\":true,\"color\":\"FFFFFF\",\"lang\":\"es\",\"devices\":[]}"
      "${rgbSet} status")
    (defvar led_swatches "${lib.escape [ "\"" ] (builtins.toJSON swatches)}")

    (defwindow leds
      :monitor 0
      :geometry (geometry :x "0px" :y "6px" :width "${toString width}px" :anchor "top left")
      :stacking "overlay"
      :namespace "eww-leds"
      :exclusive false
      :focusable false
      (leds))

    (defwindow leds-closer
      :monitor 0
      :geometry (geometry :x "0px" :y "-100px" :width "100%" :height "200%" :anchor "top left")
      :stacking "overlay"
      :namespace "eww-closer"
      :exclusive false
      :focusable false
      (eventbox :onclick "${popup}/bin/leds-popup close" (box)))

    ; Colours for `target` ("color" for the general one, "device KEY color"
    ; for one device): the swatches, the wallpaper's accent, and a hue slider
    ; for anything else. `current` is ringed.
    (defwidget led-palette [target current]
      (box :class "led-palette" :orientation "v" :space-evenly false :spacing 10
        (box :orientation "h" :space-evenly false :spacing 5
          (for s in led_swatches
            (button :class "led-swatch ''${current == s ? "active" : ""}"
              :style "background-color: #''${s};"
              :onclick "${set}/bin/leds-set ''${target} ''${s}" ""))
          (button :class "led-swatch led-accent" :tooltip {leds.lang == "en" ? "Wallpaper colour" : "Color del fondo"}
            :onclick "${set}/bin/leds-set ''${target} accent" "󰸉"))
        (scale :class "led-hue" :min 0 :max 360 :round-digits 0
          :onchange "${set}/bin/leds-set ''${target} hue:{}")))

    (defwidget led-device [d]
      (box :class "led-device ''${leds_edit == d.key ? "open" : ""}" :orientation "v" :space-evenly false
        (box :orientation "h" :space-evenly false :spacing 6
          (button :class "led-device-main" :hexpand true
            :onclick "${pkgs.eww}/bin/eww update leds_edit=''${leds_edit == d.key ? "" : d.key}"
            (box :orientation "h" :space-evenly false :spacing 12
              (label :class "led-icon" :text {d.icon})
              (box :orientation "v" :space-evenly false :hexpand true :valign "center"
                (label :class "led-name" :xalign 0 :text {d.label})
                (label :class "led-sub" :xalign 0
                  :text {!d.on ? (leds.lang == "en" ? "Off" : "Apagado") : d.own ? (leds.lang == "en" ? "Own colour" : "Color propio") : (leds.lang == "en" ? "General colour" : "Color general")}))
              (box :class "led-dot" :valign "center"
                :style "background-color: ''${d.on && leds.on ? "#" + d.color : "transparent"};")))
          (button :class "led-toggle ''${d.on ? "on" : ""}" :valign "center"
            :tooltip {d.on ? (leds.lang == "en" ? "Turn off" : "Apagar") : (leds.lang == "en" ? "Turn on" : "Encender")}
            :onclick "${set}/bin/leds-set device ''${d.key} toggle" "󰐥"))
        (revealer :reveal {leds_edit == d.key} :transition "slidedown" :duration "180ms"
          (box :class "led-device-edit" :orientation "v" :space-evenly false :spacing 10
            (led-palette :target "device ''${d.key} color" :current {d.own ? d.color : ""})
            (button :class "led-follow ''${d.own ? "" : "active"}" :halign "start"
              :onclick "${set}/bin/leds-set device ''${d.key} color general"
              {leds.lang == "en" ? "󰑓  Same as general" : "󰑓  Igual que el general"})))))

    (defwidget leds []
      (box :class "leds ''${leds.on ? "" : "all-off"}" :orientation "v" :space-evenly false :spacing 8
        (box :orientation "h" :space-evenly false :spacing 10
          (box :class "led-preview" :valign "center"
            :style "background-color: ''${leds.on ? "#" + leds.color : "transparent"};")
          (label :class "leds-title" :xalign 0 :hexpand true :text "LEDs")
          (button :class "led-toggle big ''${leds.on ? "on" : ""}"
            :tooltip {leds.on ? (leds.lang == "en" ? "Turn everything off" : "Apagar todo") : (leds.lang == "en" ? "Turn everything on" : "Encender todo")}
            :onclick "${set}/bin/leds-set power toggle" "󰐥"))
        (label :class "leds-section" :xalign 0 :text {leds.lang == "en" ? "General colour" : "Color general"})
        (led-palette :target "color" :current {leds.color})
        (label :class "leds-section" :xalign 0 :text {leds.lang == "en" ? "Devices" : "Dispositivos"})
        (for d in {leds.devices} (led-device :d d))))
  '';

  xdg.configFile."eww/eww.scss".text = lib.mkAfter ''

    // The LED popup: unified frosted-glass card with pill controls and swatches.
    .leds {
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

    .leds-title {
      font-size: 16px;
      font-weight: 600;
      color: #f2f2f7;
    }

    .led-preview {
      min-width: 16px;
      min-height: 16px;
      border-radius: 999px;
      border: 2px solid rgba(255, 255, 255, 0.28);
    }

    .leds-section {
      font-size: 12px;
      font-weight: 600;
      color: rgba(190, 190, 200, 0.72);
      padding: 6px 4px 0;
    }

    .led-swatch {
      min-width: 24px;
      min-height: 24px;
      border-radius: 999px;
      border: 2px solid rgba(255, 255, 255, 0.16);
      font-size: 13px;
      transition: border-color 120ms ease;
    }

    .led-swatch:hover {
      border-color: rgba(255, 255, 255, 0.65);
    }

    .led-swatch.active {
      border-color: #ffffff;
      box-shadow: 0 0 0 2px $accent;
    }

    .led-accent {
      background-color: $accent;
      color: #161618;
    }

    .led-hue trough {
      min-height: 10px;
      border-radius: 999px;
      background-image: linear-gradient(to right,
        #ff0000, #ffff00, #00ff00, #00ffff, #0000ff, #ff00ff, #ff0000);
    }

    .led-hue highlight {
      background-color: transparent;
    }

    .led-hue slider {
      min-width: 18px;
      min-height: 18px;
      margin: -4px;
      border-radius: 999px;
      background-color: #ffffff;
      box-shadow: 0 1px 4px rgba(0, 0, 0, 0.45);
    }

    .led-device {
      border-radius: 14px;
      transition: background-color 140ms ease;
    }

    .led-device.open {
      background-color: rgba(255, 255, 255, 0.08);
      border: 1px solid rgba(255, 255, 255, 0.10);
    }

    .led-device-main {
      padding: 8px 12px;
      border-radius: 14px;
      transition: background-color 130ms ease;
    }

    .led-device-main:hover {
      background-color: rgba(255, 255, 255, 0.10);
    }

    .led-icon {
      font-size: 20px;
      min-width: 24px;
      color: $accent;
    }

    .led-name {
      font-size: 14px;
      font-weight: 500;
      color: #f2f2f7;
    }

    .led-sub {
      font-size: 12px;
      color: rgba(190, 190, 200, 0.72);
    }

    .led-dot {
      min-width: 14px;
      min-height: 14px;
      border-radius: 999px;
      border: 2px solid rgba(255, 255, 255, 0.28);
    }

    .led-toggle {
      font-size: 16px;
      min-width: 34px;
      min-height: 34px;
      border-radius: 999px;
      color: rgba(190, 190, 200, 0.78);
      background-color: rgba(255, 255, 255, 0.08);
      transition: background-color 130ms ease, color 130ms ease;
    }

    .led-toggle:hover {
      background-color: rgba(255, 255, 255, 0.16);
      color: #ffffff;
    }

    .led-toggle.on {
      color: #161618;
      background-color: $accent;
      box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.35);
    }

    .led-toggle.big {
      min-width: 38px;
      min-height: 38px;
      font-size: 18px;
    }

    .led-device-edit {
      padding: 6px 12px 12px;
    }

    .led-follow {
      font-size: 12px;
      font-weight: 500;
      padding: 6px 14px;
      border-radius: 999px;
      color: rgba(235, 235, 242, 0.85);
      background-color: rgba(255, 255, 255, 0.08);
      transition: background-color 130ms ease, color 130ms ease;
    }

    .led-follow:hover {
      background-color: rgba(255, 255, 255, 0.14);
      color: #ffffff;
    }

    .led-follow.active {
      background-color: $accent;
      color: #161618;
      font-weight: 600;
    }

    .leds.all-off .led-icon,
    .leds.all-off .led-name {
      color: rgba(178, 178, 188, 0.58);
    }
  '';

  wayland.windowManager.hyprland.settings.layerrule = [
    "blur, eww-leds"
    "ignorealpha 0.2, eww-leds"
  ];
}
