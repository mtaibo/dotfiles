{ config, lib, pkgs, osConfig ? null, ... }:
let
  width = 380;

  # Only where the system drives the LEDs (hosts/desktop/rgb.nix).
  hasRgb = osConfig != null && osConfig.systemd.services ? rgb-color;
  rgbSet = "/run/current-system/sw/bin/rgb-set";
  # The wallpaper's colour, written by matugen (wallpaper.nix).
  accentFile = "${config.xdg.configHome}/cider/accent";
  i = config.dotfiles.icons.glyph;
  deviceIcons = {
    motherboard = i.fan;
    gpu = i.gpu;
    dram = i.ram;
    keyboard = i.keyboard;
    mouse = i.mouse;
  };

  # `rgb-set` plus "accent" as a colour: the wallpaper's (wallpaper.nix).
  set = pkgs.writeShellApplication {
    name = "leds-set";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      args=()
      for a in "$@"; do
        if [ "$a" = accent ]; then
          a=$(tr -d '#[:space:]' < ${accentFile})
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
    runtimeInputs = with pkgs; [ eww gnugrep ];
    text = ''
      close() { eww close leds leds-closer >/dev/null 2>&1 || true; eww update leds_open=false leds_edit=""; }
      if [ "''${1:-}" = close ] || eww active-windows 2>/dev/null | grep -q '^leds:'; then
        close
        exit 0
      fi
      eww-popup close-others leds
      eww update leds_open=true
      eww-popup open leds ${toString width}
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
    (defvar led_icons "${lib.escape [ "\"" ] (builtins.toJSON deviceIcons)}")
    (defvar led_swatches "${lib.escape [ "\"" ] (builtins.toJSON swatches)}")

    (defwindow leds
      :geometry (geometry :x "0px" :y "6px" :width "${toString width}px" :anchor "top left")
      :stacking "overlay"
      :namespace "eww-leds"
      :exclusive false
      :focusable false
      (leds))

    (defwindow leds-closer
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
            :onclick "${set}/bin/leds-set ''${target} accent" "${i.photo}"))
        (scale :class "led-hue" :min 0 :max 360 :round-digits 0
          :onchange "${set}/bin/leds-set ''${target} hue:{}")))

    (defwidget led-device [d]
      (box :class "led-device ''${leds_edit == d.key ? "open" : ""}" :orientation "v" :space-evenly false
        (box :class "led-row" :orientation "h" :space-evenly false :spacing 8
          (button :class "row" :hexpand true
            :onclick "${pkgs.eww}/bin/eww update leds_edit=''${leds_edit == d.key ? "" : d.key}"
            (box :orientation "h" :space-evenly false :spacing 12
              (label :class "row-icon" :text {led_icons[d.key] ?: "${i.lightbulb}"})
              (box :orientation "v" :space-evenly false :hexpand true :valign "center"
                (label :class "row-name" :xalign 0 :text {d.label})
                (label :class "row-sub" :xalign 0
                  :text {!d.on ? (leds.lang == "en" ? "Off" : "Apagado") : d.own ? (leds.lang == "en" ? "Own colour" : "Color propio") : (leds.lang == "en" ? "General colour" : "Color general")}))
              (box :class "led-dot" :valign "center"
                :style "background-color: ''${d.on && leds.on ? "#" + d.color : "transparent"};")))
          (button :class "switch ''${d.on && leds.on ? "on" : ""}" :valign "center"
            :onclick "${set}/bin/leds-set device ''${d.key} toggle"
            (box :class "knob" :halign {d.on && leds.on ? "end" : "start"})))
        (revealer :reveal {leds_edit == d.key} :transition "slidedown" :duration "180ms"
          (box :class "led-device-edit" :orientation "v" :space-evenly false :spacing 10
            (led-palette :target "device ''${d.key} color" :current {d.own ? d.color : ""})
            (button :class "pill" :halign "start" :visible {d.own}
              :onclick "${set}/bin/leds-set device ''${d.key} color general"
              {leds.lang == "en" ? "Same as general" : "Igual que el general"})))))

    (defwidget leds []
      (box :class "leds ''${leds.on ? "" : "all-off"}" :orientation "v" :space-evenly false
        (popup-header :icon {leds.on ? "${i.lightbulb}" : "${i.lightbulb-off}"} :title "LEDs"
          :sub {leds.on ? (leds.lang == "en" ? "On" : "Encendidos") : (leds.lang == "en" ? "Off" : "Apagados")}
          :on {leds.on} :tint {leds.on ? "color: #" + leds.color + ";" : ""}
          :onclick "${set}/bin/leds-set power toggle")
        (label :class "section" :xalign 0 :text {leds.lang == "en" ? "General colour" : "Color general"})
        (led-palette :target "color" :current {leds.color})
        (label :class "section" :xalign 0 :text {leds.lang == "en" ? "Devices" : "Dispositivos"})
        (box :orientation "v" :space-evenly false :spacing 2
          (for d in {leds.devices} (led-device :d d)))))
  '';

  xdg.configFile."eww/eww.scss".text = lib.mkAfter ''

    .leds {
      @extend %popup-card;
    }

    .led-palette {
      padding: 2px 10px 4px;
    }

    .led-swatch {
      min-width: 23px;
      min-height: 23px;
      border-radius: 999px;
      border: 2px solid rgba(255, 255, 255, 0.16);
      font-size: 11px;
      transition: border-color 150ms ease;
    }

    .led-swatch:hover {
      border-color: rgba(255, 255, 255, 0.60);
    }

    .led-swatch.active {
      border-color: #ffffff;
    }

    .led-accent {
      color: $label;
      background-color: $fill;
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
    }

    .led-row {
      padding-right: 6px;
    }

    .led-device {
      border-radius: 12px;
    }

    .led-device.open {
      background-color: $hover;
    }

    .led-dot {
      min-width: 12px;
      min-height: 12px;
      border-radius: 999px;
      border: 2px solid rgba(255, 255, 255, 0.28);
    }

    .led-device-edit {
      padding: 6px 2px 10px;
    }

    .all-off .row-name,
    .all-off .row-icon {
      color: $label-3;
    }
  '';

  wayland.windowManager.hyprland.settings.layerrule = [
    "blur, eww-leds"
    "ignorealpha 0.2, eww-leds"
  ];
}
