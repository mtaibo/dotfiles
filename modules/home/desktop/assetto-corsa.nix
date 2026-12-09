{ lib, pkgs, ... }:
let
  # Assetto Corsa sessions that start straight away from the launcher, with
  # none of Content Manager's menus (its dropdowns render black under
  # Wine/XWayland). Each preset is a practice session; the game runs with
  # Custom Shaders Patch and Sol, set up in the Proton prefix (brain: the
  # Assetto Corsa note in projects/dotfiles).
  presets = {
    spa-gt3 = {
      name = "Spa · Mercedes SLS AMG GT3";
      track = "spa";
      car = "mercedes_sls_gt3";
      skin = "0_AMG";
    };
    spa-r8 = {
      name = "Spa · Audi R8 V10 Plus";
      track = "spa";
      car = "ks_audi_r8_plus";
      skin = "00_brilliant_red_t";
    };
  };

  presetCases = lib.concatStrings (lib.mapAttrsToList (id: p: ''
    ${id}) track=${p.track} car=${p.car} skin=${p.skin} ;;
  '') presets);

  # Steam launch options: `DXVK_FRAME_RATE=141 gamemoderun ac-steam %command%`.
  # When ac-drive left its flag, run acs.exe (the game, which reads the
  # session from race.ini) instead of AssettoCorsa.exe (Content Manager).
  # Without the flag, starting AC from Steam opens Content Manager as usual.
  ac-steam = pkgs.writeShellApplication {
    name = "ac-steam";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      flag="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/ac-drive.pending"
      if [ -e "$flag" ]; then
        rm -f "$flag"
        args=()
        for a in "$@"; do
          case "$a" in *AssettoCorsa.exe) a="''${a%AssettoCorsa.exe}acs.exe" ;; esac
          args+=("$a")
        done
        set -- "''${args[@]}"
      fi
      exec "$@"
    '';
  };

  # ac-drive PRESET: write the session and assists into AC's Proton prefix,
  # leave the flag for ac-steam and launch the game through Steam without
  # showing Steam's window.
  ac-drive = pkgs.writeShellApplication {
    name = "ac-drive";
    runtimeInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.gnused pkgs.procps pkgs.util-linux pkgs.libnotify ];
    text = ''
      fail() { notify-send -a "Assetto Corsa" "No se pudo arrancar" "$1"; echo "$1" >&2; exit 1; }

      case "''${1:-}" in
      ${presetCases}
        *) echo "usage: ac-drive ${lib.concatStringsSep "|" (lib.attrNames presets)}" >&2; exit 2 ;;
      esac

      # The prefix is in whichever Steam library holds the game.
      steam_dir="$HOME/.local/share/Steam"
      cfg=""
      while read -r lib; do
        c="$lib/steamapps/compatdata/244210/pfx/drive_c/users/steamuser/Documents/Assetto Corsa/cfg"
        [ -d "$c" ] && { cfg=$c; break; }
      done < <(grep -o '"path"[[:space:]]*"[^"]*"' "$steam_dir/steamapps/libraryfolders.vdf" | sed 's/.*"\([^"]*\)"$/\1/')
      [ -n "$cfg" ] || fail "No encuentro la configuración de Assetto Corsa en ninguna biblioteca de Steam."
      pgrep -f '[S]teamLaunch AppId=244210' > /dev/null && fail "Assetto Corsa ya está abierto."

      cat > "$cfg/race.ini" <<EOF
      [HEADER]
      VERSION=2

      [RACE]
      TRACK=$track
      CONFIG_TRACK=
      MODEL=$car
      MODEL_CONFIG=
      CARS=1
      AI_LEVEL=98
      FIXED_SETUP=0
      PENALTIES=1
      SKIN=$skin
      DRIFT_MODE=0
      JUMP_START_PENALTY=0

      [CAR_0]
      SETUP=
      SKIN=$skin
      MODEL=-
      MODEL_CONFIG=
      BALLAST=0
      RESTRICTOR=0
      DRIVER_NAME=Miguel Taibo

      [SESSION_0]
      NAME=Practice
      TYPE=1
      DURATION_MINUTES=0
      SPAWN_SET=PIT

      ; 15:00 (AC's sun angle is 0 at 13:00 and moves 16 degrees an hour),
      ; a few clouds with Sol.
      [LIGHTING]
      SUN_ANGLE=32
      TIME_MULT=1
      CLOUD_SPEED=0.2

      [WEATHER]
      NAME=sol_02_few_clouds

      [TEMPERATURE]
      AMBIENT=20
      ROAD=26

      [WIND]
      SPEED_KMH_MIN=5
      SPEED_KMH_MAX=5
      DIRECTION_DEG=0

      [DYNAMIC_TRACK]
      SESSION_START=100
      SESSION_TRANSFER=100
      RANDOMNESS=0
      LAP_GAIN=1

      [GROOVE]
      VIRTUAL_LAPS=10
      MAX_LAPS=30
      STARTING_LAPS=0

      [GHOST_CAR]
      RECORDING=0
      PLAYING=0
      SECONDS_ADVANTAGE=0
      LOAD=0
      FILE=
      ENABLED=0

      [REPLAY]
      FILENAME=
      ACTIVE=0

      [REMOTE]
      ACTIVE=0

      [LAP_INVALIDATOR]
      ALLOWED_TYRES_OUT=-1

      [BENCHMARK]
      ACTIVE=0

      [RESTART]
      ACTIVE=0

      [OPTIONS]
      USE_MPH=0
      EOF

      # Beginner assists on a gamepad: factory ABS and traction control,
      # automatic gears and clutch, ideal line, no damage.
      cat > "$cfg/assists.ini" <<EOF
      [ASSISTS]
      IDEAL_LINE=1
      AUTO_BLIP=1
      STABILITY_CONTROL=0
      AUTO_BRAKE=0
      AUTO_SHIFTER=1
      ABS=1
      TRACTION_CONTROL=1
      AUTO_CLUTCH=1
      VISUALDAMAGE=0
      DAMAGE=0
      FUEL_RATE=1
      TYRE_WEAR=1
      TYRE_BLANKETS=1
      SLIPSTREAM=1
      EOF

      touch "''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/ac-drive.pending"
      if pgrep -x steam > /dev/null; then
        exec steam -applaunch 244210
      fi
      setsid -f steam -silent -applaunch 244210 > /dev/null 2>&1
    '';
  };
in
{
  home.packages = [ ac-steam ac-drive ];

  # One launcher entry per preset (vicinae lists desktop entries).
  xdg.desktopEntries = lib.mapAttrs' (id: p: lib.nameValuePair "assetto-corsa-${id}" {
    name = "Assetto Corsa: ${p.name}";
    comment = "Práctica directa, sin Content Manager";
    exec = "ac-drive ${id}";
    icon = "steam_icon_244210";
    terminal = false;
    categories = [ "Game" ];
  }) presets;
}
