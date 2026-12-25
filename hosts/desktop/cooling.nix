# Desktop cooling and power management (Gigabyte B760M DS3H DDR4 + i7-13700K):
# out-of-tree it87 (IT8689E), fan curve daemon, dynamic RAPL power cap and the
# GameMode 90 W gaming ceiling.
{ config, lib, pkgs, ... }:
let
  # While a game runs, cap the 13700K package to 90 W and leave /run/cpu-game-cap
  # so cpu-power-limit lowers its ceiling too; restore previous limits on exit.
  cpuGameCap = pkgs.writeShellApplication {
    name = "cpu-game-cap";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      rapl=/sys/class/powercap/intel-rapl:0
      saved=/run/cpu-game-cap
      [ -d "$rapl" ] || exit 0
      if [ "''${1:-}" = on ]; then
        [ -e "$saved" ] || cat "$rapl"/constraint_{0,1}_power_limit_uw > "$saved"
        for c in 0 1; do echo 90000000 > "$rapl/constraint_''${c}_power_limit_uw"; done
      elif [ -e "$saved" ]; then
        { read -r pl1; read -r pl2; } < "$saved"
        echo "$pl1" > "$rapl/constraint_0_power_limit_uw"
        echo "$pl2" > "$rapl/constraint_1_power_limit_uw"
        rm "$saved"
      fi
    '';
  };
  cap = "/run/wrappers/bin/sudo -n ${cpuGameCap}/bin/cpu-game-cap";
in {
  boot.kernelModules = [ "it87" ];

  # Out-of-tree frankcrawford/it87 with the Nov 2026 IT8689E bank fix (#96),
  # installed into updates/ so depmod picks it over the in-tree driver.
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

  environment.systemPackages = [ pkgs.lm_sensors ];

  dotfiles.gamemode.start = [ "${cap} on" ];
  dotfiles.gamemode.end = [ "${cap} off" ];

  security.sudo.extraRules = [{
    groups = [ "gamemode" ];
    commands = [{
      command = "${cpuGameCap}/bin/cpu-game-cap";
      options = [ "NOPASSWD" ];
    }];
  }];

  # Case/radiator fans (it8689 pwm2–4) follow CPU temperature.
  # Requires SYS_FAN1–3 set to "Voltage" in BIOS Smart Fan 6.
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

      target() {
        local t=$1
        if [ "$t" -le 45 ]; then echo 30
        elif [ "$t" -le 65 ]; then echo $(( 30 + (t - 45) * 20 / 20 ))
        elif [ "$t" -le 75 ]; then echo $(( 50 + (t - 65) * 20 / 10 ))
        elif [ "$t" -le 85 ]; then echo $(( 70 + (t - 75) * 30 / 10 ))
        else echo 100
        fi
      }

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

  # Dynamic RAPL ceiling: 110 W general, 90 W during games, stepping down to
  # 60 W if the 20 s averaged package temp stays >= 90 °C.
  systemd.services.cpu-power-limit = {
    description = "Cap the CPU package power (110 W, 90 W in games, lower when hot)";
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.coreutils ];
    script = ''
      rapl=/sys/class/powercap/intel-rapl:0
      c=""
      for _ in $(seq 30); do
        for x in /sys/class/hwmon/hwmon*; do
          if [ "$(cat "$x/name")" = coretemp ]; then c=$x; break; fi
        done
        [ -n "$c" ] && break
        sleep 1
      done
      [ -n "$c" ] || { echo "no coretemp"; exit 1; }

      limit=110
      avg=$(( $(cat "$c/temp1_input") / 100 ))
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

  # Bazzite's signed EAC kernel lacks the IT8689E bank fix; let BIOS Smart Fan 6
  # control the fans during EAC boots instead.
  specialisation.eac.configuration = {
    boot.blacklistedKernelModules = [ "it87" ];
    systemd.services.fan-curve.enable = lib.mkForce false;
  };
}
