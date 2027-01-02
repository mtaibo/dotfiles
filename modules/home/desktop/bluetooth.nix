{ config, lib, pkgs, ... }:
let
  i = config.dotfiles.icons.glyph;
  width = 380;
  busy = ''"$XDG_RUNTIME_DIR/bluetooth-busy"'';

  # The bar's island: the Bluetooth icon, crossed out when it's off and with
  # dots when something is connected. The tooltip names what is.
  status = pkgs.writeShellApplication {
    name = "waybar-bluetooth";
    runtimeInputs = with pkgs; [ bluez coreutils gnugrep jq ];
    text = ''
      en=$([ "$(cat "$XDG_RUNTIME_DIR/system-language" 2>/dev/null)" = en ] && echo 1 || true)
      if ! bluetoothctl show 2>/dev/null | grep -q "Powered: yes"; then
        tip=$([ -n "$en" ] && echo "Bluetooth off" || echo "Bluetooth apagado")
        jq -cn --arg tip "$tip" '{text: "${i.bluetooth-off}", class: "off", tooltip: $tip}'
        exit 0
      fi
      names=$(bluetoothctl devices Connected 2>/dev/null | cut -d' ' -f3- || true)
      if [ -n "$names" ]; then
        jq -cn --arg tip "$names" '{text: "${i.bluetooth-connected}", class: "connected", tooltip: $tip}'
      else
        tip=$([ -n "$en" ] && echo "Nothing connected" || echo "Nada conectado")
        jq -cn --arg tip "$tip" '{text: "${i.bluetooth}", class: "on", tooltip: $tip}'
      fi
    '';
  };

  # Everything the popup shows, as JSON, polled while it's open: whether the
  # adapter is on and scanning, my devices (the paired ones, connected first)
  # and the ones with a name it has just found nearby.
  info = pkgs.writeShellApplication {
    name = "bluetooth-info";
    runtimeInputs = with pkgs; [ bluez coreutils gnugrep jq ];
    text = ''
      lang=$([ "$(cat "$XDG_RUNTIME_DIR/system-language" 2>/dev/null)" = en ] && echo en || echo es)
      show=$(bluetoothctl show 2>/dev/null || true)
      powered=$(grep -q "Powered: yes" <<< "$show" && echo true || echo false)
      scanning=$(grep -q "Discovering: yes" <<< "$show" && echo true || echo false)
      pending=$(cat ${busy} 2>/dev/null || true)

      devices=$(
        if [ "$powered" = true ]; then
          bluetoothctl devices 2>/dev/null | cut -d' ' -f2 | while read -r mac; do
            bluetoothctl info "$mac" 2>/dev/null | jq -R -s --arg mac "$mac" '
              [split("\n")[] | capture("^\\s+(?<key>[^:]+): (?<value>.*)$")] | from_entries
              | select(.Name != null)
              | {
                  mac: $mac,
                  name: .Name,
                  icon: (.Icon // ""),
                  paired: (.Paired == "yes"),
                  connected: (.Connected == "yes"),
                  battery: ((."Battery Percentage" // "") | capture("\\((?<n>[0-9]+)\\)").n // "")
                }'
          done
        fi | jq -s '.'
      )

      jq -cn --argjson powered "$powered" --argjson scanning "$scanning" \
        --arg busy "$pending" --arg lang "$lang" --argjson devices "$devices" '
        def glyph: {
          "audio-headphones": "${i.headphones}", "audio-headset": "${i.headset}", "audio-card": "${i.speaker}",
          "input-keyboard": "${i.keyboard}", "input-mouse": "${i.mouse}", "input-gaming": "${i.gamepad}",
          "input-tablet": "${i.tablet}", "phone": "${i.iphone}", "computer": "${i.desktop}", "video-display": "${i.desktop}"
        }[.] // "${i.bluetooth}";
        def say($es; $en): if $lang == "en" then $en else $es end;
        ($devices
          | sort_by((.connected | not), (.name | ascii_downcase))
          | map(. + {
              glyph: (.icon | glyph),
              busy: (.mac == $busy),
              state: (if .mac == $busy and .connected then say("Desconectando…"; "Disconnecting…")
                elif .mac == $busy then say("Conectando…"; "Connecting…")
                elif .connected then say("Conectado"; "Connected") + (if .battery != "" then " · \(.battery) %" else "" end)
                elif .paired then say("No conectado"; "Not connected")
                else "" end)
            })) as $all
        | {
            $powered, $scanning, $lang,
            mine: ($all | map(select(.paired))),
            nearby: ($all | map(select(.paired | not)))
          }'
    '';
  };

  # bluetooth-device MAC: disconnects it if it's connected; otherwise pairs
  # it (the first time) and connects it. In the background, so the popup
  # shows "Connecting…" meanwhile.
  # bluetooth-device MAC forget: unpairs it; to use it again it has to be
  # paired from scratch.
  device = pkgs.writeShellApplication {
    name = "bluetooth-device";
    runtimeInputs = with pkgs; [ bluez coreutils gnugrep util-linux procps ];
    text = ''
      mac=$1
      if [ "''${2:-}" = forget ]; then
        bluetoothctl remove "$mac" >/dev/null 2>&1 || true
        pkill -u "$(id -u)" -RTMIN+10 -x .waybar-wrapped || true
        exit 0
      fi
      if [ "''${2:-}" != run ]; then
        setsid -f "$0" "$mac" run >/dev/null 2>&1
        exit 0
      fi
      echo "$mac" > ${busy}
      trap 'rm -f ${busy}; pkill -u "$(id -u)" -RTMIN+10 -x .waybar-wrapped || true' EXIT
      inf=$(bluetoothctl info "$mac" 2>/dev/null || true)
      if grep -q "Connected: yes" <<< "$inf"; then
        bluetoothctl disconnect "$mac" >/dev/null 2>&1 || true
      else
        # Trusted first, so bluetoothd lets its services (a controller's
        # HID) in without asking, instead of dropping it right after it
        # connects.
        bluetoothctl trust "$mac" >/dev/null 2>&1 || true
        if ! grep -q "Paired: yes" <<< "$inf"; then
          # Pairing needs an agent to answer the device, and a one-shot
          # `bluetoothctl pair` has none, so it failed and left the device
          # trusted but not bonded. Keep one session open with an agent
          # until it's paired or 20 s go by.
          {
            printf 'agent NoInputNoOutput\ndefault-agent\npair %s\n' "$mac"
            for _ in $(seq 20); do
              sleep 1
              bluetoothctl info "$mac" 2>/dev/null | grep -q "Paired: yes" && break
            done
            echo quit
          } | bluetoothctl >/dev/null 2>&1 || true
        fi
        # Pairing usually leaves it connected already.
        if ! bluetoothctl info "$mac" 2>/dev/null | grep -q "Connected: yes"; then
          bluetoothctl --timeout 15 connect "$mac" >/dev/null 2>&1 || true
        fi
      fi
    '';
  };

  # bluetooth-power: turns the adapter on or off.
  power = pkgs.writeShellApplication {
    name = "bluetooth-power";
    runtimeInputs = with pkgs; [ bluez gnugrep procps util-linux ];
    text = ''
      if bluetoothctl show | grep -q "Powered: yes"; then
        bluetoothctl power off >/dev/null
      else
        rfkill unblock bluetooth 2>/dev/null || true
        bluetoothctl power on >/dev/null
      fi
      pkill -u "$(id -u)" -RTMIN+10 -x .waybar-wrapped || true
    '';
  };

  # Click the Bluetooth island: open the popup under the click and look for
  # new devices while it's open, or close it if it's already open. Like the
  # player's, a clear window behind it closes it on a click anywhere else;
  # opening one popup closes the other.
  popup = pkgs.writeShellApplication {
    name = "bluetooth-popup";
    runtimeInputs = with pkgs; [ eww bluez coreutils gnugrep util-linux procps ];
    text = ''
      stop_scan() { pkill -u "$(id -u)" -f "bluetoothctl --timeout 120 scan on" || true; }
      close() { eww close bluetooth bluetooth-closer >/dev/null 2>&1 || true; eww update bt_open=false bt_forget=""; stop_scan; }
      if [ "''${1:-}" = close ] || eww active-windows 2>/dev/null | grep -q '^bluetooth:'; then
        close
        exit 0
      fi
      eww-popup close-others bluetooth
      eww update bt_open=true
      eww-popup open bluetooth ${toString width}
      # Scans for two minutes at most, in case the popup is left open.
      stop_scan
      setsid -f bluetoothctl --timeout 120 scan on >/dev/null 2>&1
    '';
  };

  # A device's icon, name and state, in both of the popup's lists.
  deviceName = ''
    (box :orientation "h" :space-evenly false :spacing 12
      (label :class "row-icon" :text {dev.glyph})
      (box :orientation "v" :space-evenly false :hexpand true :valign "center"
        (label :class "row-name" :xalign 0 :text {dev.name} :limit-width 28 :show-truncated true)
        (label :class "row-sub" :xalign 0 :visible {dev.state != ""} :text {dev.state})))'';
in {
  # The bar's island is in waybar.nix.
  home.packages = [ pkgs.bluez status info device power popup ];

  xdg.configFile."eww/eww.yuck".text = lib.mkAfter ''

    (defvar bt_open false)
    ; The device being asked about before forgetting it ("" for none).
    (defvar bt_forget "")
    (defpoll bt :interval "1s" :run-while bt_open
      :initial "{\"powered\":false,\"scanning\":false,\"lang\":\"es\",\"mine\":[],\"nearby\":[]}"
      "${info}/bin/bluetooth-info")

    (defwindow bluetooth
      :geometry (geometry :x "0px" :y "6px" :width "${toString width}px" :anchor "top left")
      :stacking "overlay"
      :namespace "eww-bluetooth"
      :exclusive false
      :focusable false
      (bluetooth))

    (defwindow bluetooth-closer
      :geometry (geometry :x "0px" :y "-100px" :width "100%" :height "200%" :anchor "top left")
      :stacking "overlay"
      :namespace "eww-closer"
      :exclusive false
      :focusable false
      (eventbox :onclick "${popup}/bin/bluetooth-popup close" (box)))

    ; The × asks first: a wrong click would leave the keyboard or the mouse
    ; without its pairing.
    (defwidget bt-mine [dev]
      (box :orientation "v" :space-evenly false
        (box :class "row ''${dev.connected ? "active" : ""} ''${dev.busy ? "busy" : ""}"
          :orientation "h" :space-evenly false :spacing 6 :visible {bt_forget != dev.mac}
          (button :hexpand true :onclick "${device}/bin/bluetooth-device ''${dev.mac}"
            ${deviceName})
          (button :class "round" :valign "center"
            :tooltip {bt.lang == "en" ? "Forget" : "Olvidar"}
            :onclick "${pkgs.eww}/bin/eww update bt_forget=''${dev.mac}" "${i.xmark}"))
        (box :class "row active" :orientation "h" :space-evenly false :spacing 6 :visible {bt_forget == dev.mac}
          (box :orientation "v" :space-evenly false :hexpand true :valign "center"
            (label :class "row-name" :xalign 0 :text {bt.lang == "en" ? "Forget it?" : "¿Olvidar?"})
            (label :class "row-sub" :xalign 0 :text {dev.name} :limit-width 20 :show-truncated true))
          (button :class "pill" :valign "center" :onclick "${pkgs.eww}/bin/eww update bt_forget="
            {bt.lang == "en" ? "Cancel" : "Cancelar"})
          (button :class "pill danger" :valign "center"
            :onclick "${device}/bin/bluetooth-device ''${dev.mac} forget; ${pkgs.eww}/bin/eww update bt_forget="
            {bt.lang == "en" ? "Forget" : "Olvidar"}))))

    (defwidget bluetooth []
      (box :class "bluetooth" :orientation "v" :space-evenly false
        (popup-header :icon {bt.powered ? "${i.bluetooth}" : "${i.bluetooth-off}"} :title "Bluetooth"
          :sub {!bt.powered ? (bt.lang == "en" ? "Off" : "Apagado") : bt.scanning ? (bt.lang == "en" ? "Looking for devices…" : "Buscando dispositivos…") : (bt.lang == "en" ? "On" : "Encendido")}
          :on {bt.powered} :onclick "${power}/bin/bluetooth-power")
        (box :orientation "v" :space-evenly false :visible {bt.powered}
          (label :class "section" :xalign 0 :visible {arraylength(bt.mine) > 0}
            :text {bt.lang == "en" ? "My devices" : "Mis dispositivos"})
          (box :orientation "v" :space-evenly false :spacing 2
            (for dev in {bt.mine} (bt-mine :dev dev)))
          (label :class "section" :xalign 0 :text {bt.lang == "en" ? "Nearby" : "Cerca"})
          (label :class "row-sub bt-empty" :xalign 0 :visible {arraylength(bt.nearby) == 0}
            :text {bt.lang == "en" ? "Put the device in pairing mode" : "Pon el dispositivo en modo emparejar"})
          ; Long lists scroll instead of running off the screen.
          (scroll :vscroll true :hscroll false :visible {arraylength(bt.nearby) > 0}
            :height {min(arraylength(bt.nearby), 6) * 42}
            (box :orientation "v" :space-evenly false :spacing 2 :valign "start"
              (for dev in {bt.nearby}
                (button :class "row bt-near ''${dev.busy ? "busy" : ""}"
                  :onclick "${device}/bin/bluetooth-device ''${dev.mac}"
                  ${deviceName})))))))
  '';

  xdg.configFile."eww/eww.scss".text = lib.mkAfter ''

    .bluetooth {
      @extend %popup-card;
    }

    .busy {
      opacity: 0.6;
    }

    .bt-near {
      min-height: 24px;
    }

    .bt-empty {
      padding: 4px 10px 8px;
    }

    .pill.danger {
      color: $red;
    }
  '';

  wayland.windowManager.hyprland.settings.layerrule = [
    "blur, eww-bluetooth"
    "ignorealpha 0.2, eww-bluetooth"
  ];
}
