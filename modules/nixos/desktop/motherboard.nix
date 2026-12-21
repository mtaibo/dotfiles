{ config, lib, pkgs, inputs, ... }:
let
  # From unstable: 1.x knows the desktop's Gigabyte RTX 4070 Eagle OC, which
  # 0.9 (stable) doesn't.
  openrgb = inputs.nixpkgs-unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system}.openrgb;
  dir = "/var/lib/rgb";
  defaultConfig = ''{"on":true,"color":"FFFFFF","devices":{}}'';

  # The colour a device gets from config.json: black (off) when everything
  # or that device is off, else its own colour or the general one.
  effectiveJq = pkgs.writeText "rgb-effective.jq" ''
    . as $c | ($c.devices[$k] // {}) as $d
    | if ($c.on | not) or ($d.on == false) then "000000"
      elif ($d.color // "") != "" then $d.color
      else $c.color end
  '';

  # OpenRGB's detailed list as "index|type|mode|D_LED zones|name" lines. The
  # mode is Static where the device has it and Direct otherwise (the GPU has
  # only Direct, and one device refusing a mode stops OpenRGB from setting
  # the rest). D_LED zones are the board's ARGB headers.
  parseAwk = pkgs.writeText "rgb-parse.awk" ''
    function flush() {
      if (idx != "") print idx "|" type "|" mode "|" zones "|" name
      idx = ""; type = ""; mode = ""; zones = ""
    }
    /^[0-9]+: / { flush(); idx = $1; sub(":", "", idx); name = $0; sub(/^[0-9]+: /, "", name) }
    /^ *Type:/ { type = $0; sub(/^ *Type: */, "", type) }
    /^ *Modes:/ {
      m = tolower($0); gsub(/[\[\]']/, "", m)
      if (m ~ / static( |$)/) mode = "static"
      else if (m ~ / direct( |$)/) mode = "direct"
    }
    /^ *Zones:/ {
      z = $0; sub(/^ *Zones: */, "", z)
      n = patsplit(z, zs, /'[^']*'|[^ ]+/)
      for (i = 1; i <= n; i++)
        if (zs[i] ~ /^D_LED[0-9]*$/) zones = zones (zones == "" ? "" : " ") (i - 1)
    }
    END { flush() }
  '';

  # The popup's view of things: config.json joined with the devices the
  # service found, with names, icons and the colour each one shows.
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

  # `rgb-set` changes /var/lib/rgb/config.json and has the service apply it:
  #   rgb-set color COLOUR               general colour (turns the LEDs on)
  #   rgb-set power on|off|toggle        all LEDs
  #   rgb-set device KEY on|off|toggle   one device (motherboard, gpu, mouse…)
  #   rgb-set device KEY color COLOUR|general
  #   rgb-set status                     JSON for the popup
  # COLOUR is RRGGBB, #RRGGBB, rgb(r,g,b) or hue:0-360. Any account can run
  # it: polkit lets users restart the service (below).
  rgbSet = pkgs.writeShellApplication {
    name = "rgb-set";
    # The jq filters are single-quoted on purpose.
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

  # The old command, kept: `rgb-color RRGGBB` sets the general colour,
  # `rgb-color off` turns everything off.
  rgbColor = pkgs.writeShellApplication {
    name = "rgb-color";
    text = ''
      if [ "''${1:-}" = off ]; then exec ${rgbSet}/bin/rgb-set power off; fi
      exec ${rgbSet}/bin/rgb-set color "$@"
    '';
  };

  # `rk-color RRGGBB`: the Royal Kludge RK84N RGB keyboard (USB 258a:00c8),
  # which OpenRGB doesn't know, in one steady colour (`rk-color --probe`
  # only says whether it's plugged in). The message is the one rangoli
  # (github.com/rnayabed/rangoli) found by sniffing RK's own app: a 65-byte
  # feature report 0x0a on the interface that declares it, mode 17 (steady),
  # brightness 5 (max), no random colours.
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


    dev = find()
    if dev is None:
        print("no RK84N keyboard found")
        sys.exit(1)
    if sys.argv[1] == "--probe":
        sys.exit(0)

    c = bytes.fromhex(sys.argv[1])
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
  # The desktop's Gigabyte B760M DS3H DDR4 board.

  # The speaker on the board's analog out (ALC897, "Audio Interno") goes to
  # standby on its own after a few seconds of silence and takes a moment to
  # wake up, so the first words after a quiet scene were lost. Two bits of
  # noise (inaudible) keep it awake, and the output is never suspended, so
  # it keeps getting them while nothing plays too.
  services.pipewire.wireplumber.extraConfig."50-speaker-keep-awake" = {
    "monitor.alsa.rules" = [{
      matches = [{ "node.name" = "~alsa_output.pci-0000_00_1f.3.analog*"; }];
      actions.update-props = {
        "dither.noise" = 2;
        "session.suspend-timeout-seconds" = 0;
      };
    }];
  };

  # LEDs, set at boot, after suspend (the controllers forget it) and on every
  # change from `rgb-set` or the bar's popup (leds.nix): a general colour,
  # and per device on/off and an optional colour of its own. OpenRGB drives
  # the board's RGB Fusion 2 controller (USB 048d:5702, which also feeds the
  # ARGB headers), the Gigabyte GPU (I2C) and the G502 mouse; the Royal
  # Kludge keyboard goes through rk-color.
  hardware.i2c.enable = true;
  boot.kernelModules = [ "i2c-i801" "it87" ];
  services.udev.packages = [ openrgb ];
  environment.systemPackages = [ openrgb rgbSet rgbColor pkgs.lm_sensors ];

  systemd.tmpfiles.rules = [
    "d ${dir} 0775 root users -"
  ];

  systemd.services.rgb-color = {
    description = "Set the RGB LEDs to the chosen colours";
    wantedBy = [ "multi-user.target" "post-resume.target" ];
    after = [ "systemd-modules-load.service" "systemd-tmpfiles-setup.service" "post-resume.target" ];
    # The board's ARGB header (D_LED, the front fans) starts with no LEDs in
    # OpenRGB 1.x, so it would get no colour: it's sized to 120 first (more
    # than the fans have; the strip ignores the rest). The devices found go
    # to devices.json for the popup, and to the journal.
    path = with pkgs; [ gawk jq coreutils gnugrep ];
    script = ''
      cfg=${dir}/config.json
      [ -s "$cfg" ] || echo '${defaultConfig}' > "$cfg"
      # The single colour from before config.json.
      if [ -f ${dir}/color ]; then
        jq --arg c "$(cat ${dir}/color)" '.color = $c' "$cfg" > "$cfg.tmp" && mv "$cfg.tmp" "$cfg"
        rm -f ${dir}/color
      fi
      chgrp users "$cfg"; chmod 664 "$cfg"
      eff() { jq -r --arg k "$1" -f ${effectiveJq} "$cfg"; }

      list=$(${openrgb}/bin/openrgb --noautoconnect --list-detailed 2>/dev/null || true)
      echo "$list" | grep -E '^[0-9]+: |Modes:|Zones:' || true
      devs='[]'; args=()
      while IFS='|' read -r idx type mode zones name; do
        key=$(tr 'A-Z ' 'a-z_' <<< "$type")
        devs=$(jq -c --arg k "$key" --arg n "$name" '. + [{key: $k, name: $n}]' <<< "$devs")
        [ -n "$mode" ] || continue
        for z in $zones; do args+=(--device "$idx" --zone "$z" --size 120); done
        args+=(--device "$idx" --mode "$mode" --color "$(eff "$key")")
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

  # Fans and pump: the board's ITE IT8689E Super I/O, which the in-kernel
  # it87 doesn't know; the out-of-tree driver does (only after a reboot: the
  # running kernel keeps loading modules from the booted system). Gigabyte's
  # ACPI claims the chip's ports too, hence ignore_resource_conflict. Speeds
  # show up in `sensors`. The package installs it87.ko next to the kernel's
  # it87.ko.xz, and depmod indexes the kernel's; moved into updates/, which
  # depmod searches first, it wins.
  #
  # nixpkgs' it87 is from June 2024. On Gigabyte boards the IT8689E's
  # firmware curve has extra vectors (banks 2–3) that override the manual
  # duty, so pwm writes only worked on some boots (Dec 1 2026: fans stuck at
  # ~940 rpm whatever Linux wrote). Upstream master disables them
  # (frankcrawford/it87 #96, fixed Nov 2026).
  boot.extraModulePackages = let
    it87 = config.boot.kernelPackages.it87.overrideAttrs (_: {
      version = "unstable-2026-11-27";
      src = pkgs.fetchFromGitHub {
        owner = "frankcrawford";
        repo = "it87";
        rev = "8fdc406fff148c033d7535a1ac3d905f77edf3cb";
        hash = "sha256-y1V5+s173E/9nK46TayykYIki1NpNOjOxNKpk2DRmMQ=";
      };
    });
  in [
    (pkgs.runCommand "it87-updates" { } ''
      for d in ${it87}/lib/modules/*; do
        mkdir -p "$out/lib/modules/$(basename "$d")/updates"
        cp "$d/kernel/drivers/hwmon/it87.ko" "$out/lib/modules/$(basename "$d")/updates/"
      done
    '')
  ];
  boot.extraModprobeConfig = ''
    options it87 ignore_resource_conflict=1
  '';

  # The case/radiator fans (it8689 pwm2–4) follow the CPU: the BIOS curve
  # left them at 25 % with the CPU at 100 °C. 30 % up to 45 °C, then 50 % at
  # 65, 70 % at 75 and 100 % from 85. They speed up at most 10 points every
  # 2 s and slow down 2, so short bursts don't make them surge. The pump
  # (pwm1, CPU_FAN) is left to the board: it already speeds itself up.
  # Stopping the service hands the fans back to the BIOS curve.
  #
  # Needs SYS_FAN1–3 on "Voltage" in the BIOS (Smart Fan 6 → Fan Control
  # Mode). On "Auto" the board picks the mode at every boot and the fans
  # sometimes ignore the chip (stuck at ~940 rpm); on "PWM" two of them run
  # flat out whatever the duty. On "Voltage" all three follow pwm2–4.
  systemd.services.fan-curve = {
    description = "Case fans following the CPU temperature";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-modules-load.service" ];
    path = [ pkgs.coreutils ];
    script = ''
      find_hwmon() {
        for x in /sys/class/hwmon/hwmon*; do
          case "$(cat "$x/name")" in "$1" | "$1"_*) echo "$x"; return ;; esac
        done
        return 1
      }
      for _ in $(seq 30); do
        h=$(find_hwmon it8689) && c=$(find_hwmon coretemp) && break
        sleep 1
      done
      [ -n "''${h:-}" ] && [ -n "''${c:-}" ] || { echo "no it8689/coretemp"; exit 1; }

      fans="2 3 4"
      restore() { for n in $fans; do echo 2 > "$h/pwm''${n}_enable"; done; }
      trap restore EXIT
      trap 'exit 0' TERM INT
      for n in $fans; do echo 1 > "$h/pwm''${n}_enable"; done

      # Linear between the curve's points, in percent.
      target() {
        local t=$1
        if [ "$t" -le 45 ]; then echo 30
        elif [ "$t" -le 65 ]; then echo $(( 30 + (t - 45) * 20 / 20 ))
        elif [ "$t" -le 75 ]; then echo $(( 50 + (t - 65) * 20 / 10 ))
        elif [ "$t" -le 85 ]; then echo $(( 70 + (t - 75) * 30 / 10 ))
        else echo 100
        fi
      }

      # Top out at 254: with the duty at 255 the driver reports `pwm_enable`
      # 0 ("full speed"). Put manual mode back if anything else changes it,
      # and log when the fans haven't sped up after 30 s at 90 % or more
      # (they reach ~1500 rpm at 100 %), e.g. if the BIOS goes back to "Auto".
      slow=0
      cur=30
      while :; do
        want=$(target $(( $(cat "$c/temp1_input") / 1000 )))
        if [ "$want" -gt "$cur" ]; then cur=$(( want - cur > 10 ? cur + 10 : want ))
        elif [ "$want" -lt "$cur" ]; then cur=$(( cur - want > 2 ? cur - 2 : want ))
        fi
        for n in $fans; do
          if [ "$(cat "$h/pwm''${n}_enable")" != 1 ]; then
            echo "pwm$n left manual mode ($(cat "$h/pwm''${n}_enable")), setting it back"
            echo 1 > "$h/pwm''${n}_enable"
          fi
          echo $(( cur * 254 / 100 )) > "$h/pwm$n"
        done
        if [ "$cur" -ge 90 ] && [ "$(cat "$h/fan2_input")" -lt 1100 ]; then
          slow=$(( slow + 1 ))
          [ "$slow" -eq 15 ] && echo "fans not following: PWM $cur %, rpm $(cat "$h/fan2_input") $(cat "$h/fan3_input") $(cat "$h/fan4_input")"
        else
          slow=0
        fi
        sleep 2
      done
    '';
    serviceConfig.Restart = "always";
  };

  # The 13700K's voltage climbs fast above 3.5 GHz: 8 threads take 77 W at
  # 3.5 GHz and 139 W at 4.0, and with the BIOS's 241 W short-term limit the
  # hottest core reaches 100 °C within a second. The cooler moves a steady
  # ~0.3 °C/W from 20 to 158 W, so the heat is the power, not the contact.
  # Undervolting is locked on BIOS F25 (MSR 0x150 offsets read back 0). A
  # 110 W package limit (long and short term) keeps 8 threads at ~4.7 GHz
  # with the hottest core at ~80 °C, against ~5.0 GHz pinned at 100 °C
  # (brain: projects/dotfiles/desktop-cooling.md, test 6). While a game runs, steam.nix's
  # cpu-game-cap leaves /run/cpu-game-cap and the ceiling is 90 W.
  #
  # A fixed limit isn't always enough: Far Cry 5 at 90 W ran at 85–88 °C in
  # one session and 94–97 °C after two hours in another (tests 7 and 8),
  # depending on how hard it loads a few cores. So the limit follows
  # the package temperature averaged over ~20 s: down 5 W while it is at
  # 90 °C or more, up 2 W while it is at 83 °C or less, between 60 W and the
  # ceiling, waiting 15 s after each change. It also rewrites the limit if
  # anything else changes it (resume, firmware, cpu-game-cap's restore).
  systemd.services.cpu-power-limit = {
    description = "Cap the CPU package power (110 W, 90 W in games, lower when hot)";
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.coreutils ];
    script = ''
      rapl=/sys/class/powercap/intel-rapl:0
      c=""
      for x in /sys/class/hwmon/hwmon*; do
        if [ "$(cat "$x/name")" = coretemp ]; then c=$x; fi
      done
      [ -n "$c" ] || { echo "no coretemp"; exit 1; }

      limit=110
      avg=$(( $(cat "$c/temp1_input") / 100 ))   # tenths of a degree
      hold=0
      while :; do
        ceiling=110
        if [ -e /run/cpu-game-cap ]; then ceiling=90; fi
        avg=$(( (avg * 3 + $(cat "$c/temp1_input") / 100) / 4 ))
        old=$limit
        if [ "$hold" -gt 0 ]; then hold=$(( hold - 1 ))
        elif [ "$avg" -ge 900 ] && [ "$limit" -gt 60 ]; then limit=$(( limit - 5 < 60 ? 60 : limit - 5 ))
        elif [ "$avg" -le 830 ] && [ "$limit" -lt "$ceiling" ]; then limit=$(( limit + 2 ))
        fi
        if [ "$limit" -gt "$ceiling" ]; then limit=$ceiling; fi
        if [ "$limit" != "$old" ]; then
          hold=3
          echo "''${limit} W (package $(( avg / 10 )) °C averaged, ceiling ''${ceiling} W)"
        fi
        for n in 0 1; do
          f="$rapl/constraint_''${n}_power_limit_uw"
          [ "$(cat "$f")" = "''${limit}000000" ] || echo "''${limit}000000" > "$f"
        done
        sleep 5
      done
    '';
    serviceConfig.Restart = "always";
  };

  # On the EAC boot (modules/nixos/eac.nix) our patched it87 isn't loaded
  # (unsigned) and Bazzite's in-tree one lacks the frankcrawford/it87 #96 fix
  # for the IT8689E: taking manual PWM stops the radiator and front fans
  # (0 RPM). Let the BIOS Smart Fan 6 curve drive the fans there instead.
  specialisation.eac.configuration = {
    boot.blacklistedKernelModules = [ "it87" ];
    systemd.services.fan-curve.enable = lib.mkForce false;
  };
}
