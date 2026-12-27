# Desktop RGB lighting: Gigabyte RGB Fusion 2 (board + ARGB headers), Gigabyte
# RTX 4070 Eagle OC (I2C), Logitech G502 via OpenRGB 1.x, plus Royal Kludge
# RK84N RGB keyboard over hidraw. All of it stays off in remote mode
# (remote-play.nix), without touching the chosen colours.
{ pkgs, pkgsUnstable, ... }:
let
  openrgb = pkgsUnstable.openrgb;
  dir = "/var/lib/rgb";
  defaultConfig = ''{"on":true,"color":"FFFFFF","devices":{}}'';

  effectiveJq = pkgs.writeText "rgb-effective.jq" ''
    . as $c | ($c.devices[$k] // {}) as $d
    | if ($c.on | not) or ($d.on == false) then "000000"
      elif ($d.color // "") != "" then $d.color
      else $c.color end
  '';

  parseAwk = pkgs.writeText "rgb-parse.awk" ''
    function flush() {
      if (idx != "") print idx "|" type "|" mode "|" off "|" zones "|" name
      idx = ""; type = ""; mode = ""; off = ""; zones = ""
    }
    /^[0-9]+: / { flush(); idx = $1; sub(":", "", idx); name = $0; sub(/^[0-9]+: /, "", name) }
    /^ *Type:/ { type = $0; sub(/^ *Type: */, "", type) }
    /^ *Modes:/ {
      m = tolower($0); gsub(/[\[\]']/, "", m)
      if (m ~ / static( |$)/) mode = "static"
      else if (m ~ / direct( |$)/) mode = "direct"
      if (m ~ / off( |$)/) off = "off"
    }
    /^ *Zones:/ {
      z = $0; sub(/^ *Zones: */, "", z)
      n = patsplit(z, zs, /'[^']*'|[^ ]+/)
      for (i = 1; i <= n; i++)
        if (zs[i] ~ /^D_LED[0-9]*$/) zones = zones (zones == "" ? "" : " ") (i - 1)
    }
    END { flush() }
  '';

  statusJq = pkgs.writeText "rgb-status.jq" ''
    {
      es: {motherboard: "Placa y ventiladores", gpu: "Gráfica", dram: "RAM", keyboard: "Teclado", mouse: "Ratón"},
      en: {motherboard: "Board and fans", gpu: "Graphics card", dram: "RAM", keyboard: "Keyboard", mouse: "Mouse"}
    } as $labels
    | {motherboard: "󰈐", gpu: "󰢮", dram: "󰍛", keyboard: "󰌌", mouse: "󰍽"} as $icons
    | {motherboard: 0, gpu: 1, dram: 2, keyboard: 3, mouse: 4} as $order
    | {
        on: $cfg.on,
        color: $cfg.color,
        lang: $lang,
        devices: [$devs | unique_by(.key) | sort_by($order[.key] // 9) | .[]
          | . as $x | ($cfg.devices[$x.key] // {}) as $s
          | {
              key, name,
              label: ($labels[$lang][$x.key] // $x.name),
              icon: ($icons[$x.key] // "󰌵"),
              on: ($s.on != false),
              own: (($s.color // "") != ""),
              color: (if ($s.color // "") != "" then $s.color else $cfg.color end)
            }]
      }
  '';

  rgbSet = pkgs.writeShellApplication {
    name = "rgb-set";
    excludeShellChecks = [ "SC2016" ];
    runtimeInputs = with pkgs; [ coreutils gawk jq systemd procps ];
    text = ''
      cfg=${dir}/config.json
      usage() {
        echo "usage: rgb-set color COLOUR | power on|off|toggle | status" >&2
        echo "       rgb-set device KEY on|off|toggle | device KEY color COLOUR|general" >&2
        exit 1
      }

      hex() {
        local c=''${1#\#}
        if [[ "$c" =~ ^[0-9A-Fa-f]{6}$ ]]; then echo "''${c^^}"
        elif [[ "$c" =~ ^rgba?\(([0-9]+),\ *([0-9]+),\ *([0-9]+) ]]; then
          printf '%02X%02X%02X\n' "''${BASH_REMATCH[1]}" "''${BASH_REMATCH[2]}" "''${BASH_REMATCH[3]}"
        elif [[ "$c" =~ ^hue:([0-9.]+)$ ]]; then
          awk -v h="''${BASH_REMATCH[1]}" 'BEGIN {
            h = h % 360; i = int(h / 60); f = h / 60 - i; q = 1 - f
            if (i == 0) { r = 1; g = f; b = 0 } else if (i == 1) { r = q; g = 1; b = 0 }
            else if (i == 2) { r = 0; g = 1; b = f } else if (i == 3) { r = 0; g = q; b = 1 }
            else if (i == 4) { r = f; g = 0; b = 1 } else { r = 1; g = 0; b = q }
            printf "%02X%02X%02X\n", r * 255 + 0.5, g * 255 + 0.5, b * 255 + 0.5 }'
        else
          echo "bad colour: $1" >&2; exit 1
        fi
      }

      current() { cat "$cfg" 2>/dev/null || echo '${defaultConfig}'; }

      edit() {
        local tmp
        tmp=$(mktemp ${dir}/.config.XXXXXX)
        current | jq "$@" > "$tmp"
        chmod 664 "$tmp"
        mv "$tmp" "$cfg"
        systemctl restart --no-block rgb-color.service
        pkill -RTMIN+12 -x .waybar-wrapped || true
      }

      case "''${1:-}" in
        status)
          lang=$([ "$(cat "''${XDG_RUNTIME_DIR:-/nonexistent}/system-language" 2>/dev/null)" = en ] && echo en || echo es)
          devs=$(cat ${dir}/devices.json 2>/dev/null || echo '[]')
          jq -cn --argjson cfg "$(current)" --argjson devs "$devs" --arg lang "$lang" -f ${statusJq} ;;
        color)
          h=$(hex "''${2:-}")
          edit --arg h "$h" '.color = $h | .on = true' ;;
        power)
          case "''${2:-}" in
            on) edit '.on = true' ;;
            off) edit '.on = false' ;;
            toggle) edit '.on |= not' ;;
            *) usage ;;
          esac ;;
        device)
          k=''${2:-}; [ -n "$k" ] || usage
          case "''${3:-}" in
            on) edit --arg k "$k" '.devices[$k].on = true' ;;
            off) edit --arg k "$k" '.devices[$k].on = false' ;;
            toggle) edit --arg k "$k" '.devices[$k].on = (.devices[$k].on == false)' ;;
            color)
              if [ "''${4:-}" = general ]; then
                edit --arg k "$k" 'del(.devices[$k].color)'
              else
                h=$(hex "''${4:-}")
                edit --arg k "$k" --arg h "$h" '.devices[$k].color = $h | .devices[$k].on = true | .on = true'
              fi ;;
            *) usage ;;
          esac ;;
        *) usage ;;
      esac
    '';
  };

  rkColor = pkgs.writers.writePython3Bin "rk-color" { flakeIgnore = [ "E501" ]; } ''
    import fcntl
    import glob
    import os
    import sys


    def find():
        for d in sorted(glob.glob("/sys/class/hidraw/hidraw*")):
            with open(d + "/device/uevent") as f:
                if "HID_ID=0003:0000258A:000000C8" not in f.read():
                    continue
            with open(d + "/device/report_descriptor", "rb") as f:
                if b"\x85\x0a" not in f.read():
                    continue
            return "/dev/" + os.path.basename(d)
        return None


    if len(sys.argv) < 2:
        print("usage: rk-color --probe | RRGGBB", file=sys.stderr)
        sys.exit(2)

    dev = find()
    if dev is None:
        print("no RK84N keyboard found")
        sys.exit(1)
    if sys.argv[1] == "--probe":
        sys.exit(0)

    try:
        c = bytes.fromhex(sys.argv[1])
        if len(c) != 3:
            raise ValueError
    except ValueError:
        print("bad colour:", sys.argv[1], file=sys.stderr)
        sys.exit(2)

    report = bytes([0x0a, 0x01, 0x01, 0x02, 0x29, 17, 0, 3, 5]) + c + bytes([0, 5])
    report = report.ljust(65, b"\0")
    HIDIOCSFEATURE = (3 << 30) | (len(report) << 16) | (ord("H") << 8) | 0x06
    fd = os.open(dev, os.O_RDWR)
    try:
        fcntl.ioctl(fd, HIDIOCSFEATURE, report)
    finally:
        os.close(fd)
    print("keyboard set to", sys.argv[1])
  '';
in {
  hardware.i2c.enable = true;
  boot.kernelModules = [ "i2c-i801" ];
  services.udev.packages = [ openrgb ];
  environment.systemPackages = [ openrgb rgbSet ];

  systemd.tmpfiles.rules = [
    "d ${dir} 2775 root users -"
  ];

  systemd.services.rgb-color = {
    description = "Set the RGB LEDs to the chosen colours";
    wantedBy = [ "multi-user.target" "post-resume.target" ];
    after = [ "systemd-modules-load.service" "systemd-tmpfiles-setup.service" "post-resume.target" ];
    path = with pkgs; [ gawk jq coreutils gnugrep ];
    script = ''
      cfg=${dir}/config.json
      [ -s "$cfg" ] || echo '${defaultConfig}' > "$cfg"
      chgrp users "$cfg"; chmod 664 "$cfg"
      eff() {
        if [ -e /run/remote-play/user ]; then echo 000000; return; fi
        jq -r --arg k "$1" -f ${effectiveJq} "$cfg"
      }

      list=$(${openrgb}/bin/openrgb --noautoconnect --list-detailed 2>/dev/null || true)
      echo "$list" | grep -E '^[0-9]+: |Modes:|Zones:' || true
      devs='[]'; args=()
      while IFS='|' read -r idx type mode off zones name; do
        key=$(tr 'A-Z ' 'a-z_' <<< "$type")
        devs=$(jq -c --arg k "$key" --arg n "$name" '. + [{key: $k, name: $n}]' <<< "$devs")
        [ -n "$mode" ] || continue
        for z in $zones; do args+=(--device "$idx" --zone "$z" --size 120); done
        color=$(eff "$key")
        if [ "$color" = 000000 ] && [ -n "$off" ]; then
          args+=(--device "$idx" --mode off)
        else
          args+=(--device "$idx" --mode "$mode" --color "$color")
        fi
      done < <(echo "$list" | awk -f ${parseAwk})
      if [ "''${#args[@]}" -gt 0 ]; then
        ${openrgb}/bin/openrgb --noautoconnect "''${args[@]}" || true
      fi

      if ${rkColor}/bin/rk-color --probe; then
        devs=$(jq -c '. + [{key: "keyboard", name: "Royal Kludge RK84N RGB"}]' <<< "$devs")
        ${rkColor}/bin/rk-color "$(eff keyboard)" || true
      fi

      echo "$devs" > ${dir}/devices.json.tmp
      chmod 644 ${dir}/devices.json.tmp
      mv ${dir}/devices.json.tmp ${dir}/devices.json
    '';
    serviceConfig.Type = "oneshot";
  };

  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (action.id == "org.freedesktop.systemd1.manage-units" &&
          action.lookup("unit") == "rgb-color.service" &&
          subject.isInGroup("users")) {
        return polkit.Result.YES;
      }
    });
  '';
}
