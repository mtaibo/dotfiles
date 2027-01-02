# Desktop remote gaming: Sunshine (NVENC via CUDA), Tailscale, Wake-on-LAN,
# Tailscale-only SSH and headless remote-play orchestration (DP-4 off, local
# keyboard/mouse off, auto-shutdown after 30 min idle). `desktop change`
# (tools/desktop) switches between local and remote mode without rebooting.
{ config, lib, pkgs, pkgsUnstable, ... }:
let
  run = "/run/remote-play";
  machine = "/run/tpcloud-machine"; # TPCloud's Machines reads this computer's mode from its `mode` file
  piAddress = "100.117.91.125"; # tphome over Tailscale
  keysIn = file: lib.filter (k: k != "") (lib.splitString "\n" (builtins.readFile file));
  # The Pi's keys that may only control this computer. `goto claves` renews them.
  controlKeys = keysIn ../../assets/ssh/control_keys;
  dotKeys = keysIn ../../assets/ssh/tpdot_keys; # TPDot's, only for tools/dot-bridge
  dotBridge = "/etc/profiles/per-user/migueltaibo/bin/dot-bridge serve";
  wakeUrl = "http://192.168.1.160:8770/wake"; # tphome, hosts/tphome/home.nix
  hyprctl = "${config.programs.hyprland.package}/bin/hyprctl";
  jq = "${pkgs.jq}/bin/jq";
  grep = "${pkgs.gnugrep}/bin/grep";

  # The LEDs follow the mode (rgb.nix): off in remote, the chosen colours in local.
  lights = "systemctl restart --no-block rgb-color.service || true";

  detect = pkgs.writeShellScript "remote-play-detect" ''
    set -u
    PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.curl pkgs.gnused config.systemd.package ]}
    mkdir -p ${run} /var/lib/remote-play ${machine}
    echo local > ${machine}/mode
    rm -f ${run}/user
    : > ${run}/sddm.conf
    for _ in $(seq 10); do
      code=$(curl -sS -D ${run}/headers -o ${run}/wake -w '%{http_code}' --max-time 1 ${wakeUrl} 2>/dev/null)
      [ "$code" != 000 ] && break
      sleep 1
    done
    [ "$code" = 200 ] || exit 0
    read -r user time < ${run}/wake || exit 0
    case "$user" in migueltaibo|pablotaibo) ;; *) exit 0 ;; esac
    case "$time" in "" | *[!0-9]*) exit 0 ;; esac
    sent=$(sed -n 's/^[Dd]ate: *//p' ${run}/headers | tr -d '\r')
    [ -n "$sent" ] && now=$(date -d "$sent" +%s) || exit 0
    last=$(cat /var/lib/remote-play/last 2>/dev/null || echo 0)
    [ "$time" != "$last" ] || exit 0
    [ $((now - time)) -le 600 ] && [ $((time - now)) -le 60 ] || exit 0
    echo "$time" > /var/lib/remote-play/last
    echo "$user" > ${run}/user
    echo "remote $user" > ${machine}/mode
    printf '[Autologin]\nUser=%s\nSession=hyprland.desktop\n' "$user" > ${run}/sddm.conf
    ${lights}
    echo "remote boot for $user"
  '';

  isRemote = ''[ -e ${run}/user ] && [ "$(cat ${run}/user)" = "$USER" ]'';

  localInput = enabled: ''
    ${hyprctl} devices -j | ${jq} -r '(.keyboards + .mice)[].name' |
      ${grep} -vE '^(libvirtualhid|hl-virtual-keyboard)' |
      while read -r dev; do ${hyprctl} keyword "device[$dev]:enabled" ${enabled} >/dev/null; done
  '';

  # Fails if the output isn't on after 5 s.
  waitForOutput = name: ''
    for _ in $(${pkgs.coreutils}/bin/seq 25); do
      ${hyprctl} monitors -j | ${jq} -e 'any(.name == "${name}")' >/dev/null && break
      ${pkgs.coreutils}/bin/sleep 0.2
    done
    ${hyprctl} monitors -j | ${jq} -e 'any(.name == "${name}")' >/dev/null ||
      { echo "the ${name} output did not come up" >&2; exit 1; }
  '';

  session = pkgs.writeShellScript "remote-play-session" ''
    ${isRemote} || exit 0
    ${hyprctl} output create headless REMOTE
    ${hyprctl} keyword monitor REMOTE,1920x1080@60,0x0,1
    ${waitForOutput "REMOTE"}
    ${hyprctl} keyword monitor DP-4,disable
    ${localInput "false"}
  '';

  # Back to the monitor, keyboard and mouse; REMOTE only goes once the monitor is on.
  localSession = pkgs.writeShellScript "remote-play-local" ''
    ${hyprctl} keyword monitor DP-4,preferred,auto,1
    ${waitForOutput "DP-4"}
    ${localInput "true"}
    ${hyprctl} output remove REMOTE
    ${hyprctl} keyword monitor DP-4,preferred,0x0,1
    ${hyprctl} dispatch dpms on DP-4
  '';

  # Root's half of `desktop change`: local, or the user the remote mode is for.
  setMode = pkgs.writeShellScript "remote-play-mode" ''
    set -eu
    PATH=${lib.makeBinPath [ pkgs.coreutils config.systemd.package ]}
    case "$1" in
      local)
        rm -f ${run}/user
        echo local > ${machine}/mode ;;
      migueltaibo | pablotaibo)
        # Counts as use, so the idle shutdown starts from now and not from the boot.
        date +%s > ${run}/active
        echo "$1" > ${run}/user
        echo "remote $1" > ${machine}/mode ;;
      *) exit 2 ;;
    esac
    ${lights}
  '';

  stream = pkgs.writeShellScript "remote-play-stream" ''
    ${isRemote} || exit 0
    w=''${SUNSHINE_CLIENT_WIDTH:-1920}
    h=''${SUNSHINE_CLIENT_HEIGHT:-1080}
    fps=''${SUNSHINE_CLIENT_FPS:-60}
    ${hyprctl} keyword monitor "REMOTE,''${w}x''${h}@''${fps},0x0,1"
    ${hyprctl} keyword monitor DP-4,disable
    ${localInput "false"}
  '';

  # A restart cuts the stream without saying so.
  sunshineEvents = "CLIENT (CONNECTED|DISCONNECTED)|Sunshine version";

  idle = pkgs.writeShellScript "remote-play-idle" ''
    PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.gawk pkgs.iproute2 pkgs.procps config.systemd.package ]}
    [ -e ${run}/user ] || exit 0
    now=$(date +%s)
    # An open SSH connection or a running Claude (e.g. detached in tmux) counts as use.
    # The Pi's don't: it only asks how the desktop is (desktop-control).
    if [ -n "$(ss -Htn state established 'sport = :22' | awk '$4 !~ /^\[?(::ffff:)?${lib.escapeRegex piAddress}\]?:/')" ] || pgrep -x '\.claude-wrapped|claude' >/dev/null; then
      echo "$now" > ${run}/active
      exit 0
    fi
    since=$(( now - $(cut -d. -f1 /proc/uptime) ))
    last=$(journalctl -b -q _SYSTEMD_USER_UNIT=sunshine.service -o short-unix \
      -g '${sunshineEvents}' | tail -n 1)
    case "$last" in
      *"CLIENT CONNECTED"*) exit 0 ;;
      ?*) since=$(echo "$last" | awk '{ print int($1) }') ;;
    esac
    active=$(cat ${run}/active 2>/dev/null || echo 0)
    [ "$active" -gt "$since" ] && since=$active
    if [ $((now - since)) -ge 1800 ]; then
      echo "remote mode idle for 30 min: shutting down"
      systemctl poweroff
    fi
  '';

  # `desktop-control info|status|chrome|sessions|off`: what the `desktop` command (tools/desktop)
  # asks this computer. As the Pi's forced SSH command, it's all its key can do.
  control = pkgs.writeShellScriptBin "desktop-control" ''
    PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.gawk pkgs.iproute2 pkgs.procps config.systemd.package ]}
    case "''${SSH_ORIGINAL_COMMAND:-''${1:-}}" in
      off) exec systemctl poweroff ;;
      # The live monitor (tools/status); it needs a terminal.
      status | */bin/desktop-control\ status)
        PATH=/run/current-system/sw/bin exec /etc/profiles/per-user/migueltaibo/bin/status ;;
      # Claude's sessions for the Pi's `crc`: listed, picked up or closed, never opened.
      sessions | "sessions catch" | "sessions catch auto" | "sessions close "*)
        read -r _ action ref <<< "$SSH_ORIGINAL_COMMAND"
        PATH=/run/current-system/sw/bin exec /etc/profiles/per-user/migueltaibo/bin/crc-remote "''${action:-list}" ''${ref:+"$ref"} ;;
      # Chrome on this screen for Claude (chrome.nix): SSH sessions don't have one.
      chrome | */bin/desktop-control\ chrome)
        systemctl --user is-active --quiet graphical-session.target ||
          { echo "no tienes la sesión abierta en el sobremesa" >&2; exit 1; }
        pgrep -u "$(id -u)" -x chrome >/dev/null && { echo already; exit 0; }
        exec systemd-run --user --quiet --collect /etc/profiles/per-user/migueltaibo/bin/google-chrome-stable ;;
      info | "desktop-control info" | */bin/desktop-control\ info) ;;
      *) echo "usage: desktop-control info|status|chrome|sessions [catch [auto]|close <session>]|off" >&2; exit 2 ;;
    esac
    echo "mode=$(cat ${machine}/mode 2>/dev/null || { [ -e ${run}/user ] && echo "remote $(cat ${run}/user)"; } || echo local)"
    echo "uptime=$(cut -d. -f1 /proc/uptime)"
    session=$(loginctl show-seat seat0 -p ActiveSession --value 2>/dev/null)
    [ -n "$session" ] && echo "user=$(loginctl show-session "$session" -p Name --value)"
    # Neither the Pi nor the connection asking counts as someone using it.
    echo "ssh=$(ss -Htn state established 'sport = :22' |
      awk -v pi="${piAddress}" -v me="''${SSH_CONNECTION:-}" '
        BEGIN { split(me, c, " ") }
        { peer = $4; port = peer; sub(/.*:/, "", port); sub(/:[^:]*$/, "", peer); gsub(/[][]/, "", peer) }
        peer != pi && !(peer == c[1] && port == c[2]) { n++ }
        END { print n + 0 }')"
    echo "activity=$(PATH=/run/current-system/sw/bin /etc/profiles/per-user/migueltaibo/bin/status --activity 2>/dev/null)"
    pgrep -x '\.claude-wrapped|claude' >/dev/null && echo claude=1
    echo "moonlight=$(ss -Hltn 'sport = :47989' | awk 'END { print (NR > 0) }')"
    [ "$(systemctl --user is-active gta6 2>/dev/null)" = active ] && echo game=1
    journalctl -b -q _SYSTEMD_USER_UNIT=sunshine.service -g '${sunshineEvents}' 2>/dev/null |
      tail -n 1 | awk '/CLIENT CONNECTED/ { print "stream=1" }'
    exit 0
  '';

  sunshineFormat = pkgs.formats.keyValue { };
  sunshineSettings = config.services.sunshine.settings;
  localConf = sunshineFormat.generate "sunshine.conf" sunshineSettings;
  remoteConf = sunshineFormat.generate "sunshine-remote.conf" (sunshineSettings // {
    capture = "wlr";
    output_name = "0";
    global_prep_cmd = builtins.toJSON [ { do = "${stream}"; undo = ""; } ];
  });
in {
  services.sunshine = {
    enable = true;
    package = pkgsUnstable.sunshine.override {
      cudaSupport = true;
      cudaPackages = pkgsUnstable.cudaPackages;
    };
    autoStart = true;
    capSysAdmin = true;
    settings.capture = "kms";
    settings.system_tray = "disabled"; # it runs in the background, without an icon in the bar
    settings.csrf_allowed_origins = "https://desktop:47990,https://100.72.243.69:47990";
    openFirewall = true;
    applications.apps = [
      {
        name = "Desktop";
        image-path = "desktop.png";
      }
      {
        name = "GTA VI";
        cmd = "/run/current-system/sw/bin/gta6 run";
        auto-detach = "false";
      }
      {
        name = "Apagar";
        detached = [ "/run/current-system/sw/bin/systemctl poweroff" ];
      }
    ];
  };

  services.tailscale = {
    enable = true;
    package = pkgsUnstable.tailscale;
    openFirewall = true;
  };

  networking.interfaces.enp4s0.wakeOnLan.enable = true;

  services.openssh = {
    enable = true;
    openFirewall = false;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      # Drop dead mobile connections after 10 min so they don't block the idle shutdown.
      ClientAliveInterval = 60;
      ClientAliveCountMax = 10;
    };
  };
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 22 ];
  users.users.migueltaibo.openssh.authorizedKeys.keyFiles = [ ../../assets/ssh/authorized_keys ];
  # The Pi may only ask for the state, list and close Claude's sessions, watch the
  # monitor (hence the pty), open Chrome and shut it down, never open a shell.
  users.users.migueltaibo.openssh.authorizedKeys.keys =
    map (key: ''from="${piAddress}",restrict,pty,command="${control}/bin/desktop-control" ${key}'') controlKeys
    ++ map (key: ''from="${piAddress}",restrict,command="${dotBridge}" ${key}'') dotKeys;
  environment.systemPackages = [ control ];

  security.polkit.extraConfig = ''
    polkit.addRule(function (action, subject) {
      if (action.id.indexOf("org.freedesktop.login1.power-off") == 0 &&
          subject.user == "migueltaibo") {
        return polkit.Result.YES;
      }
      // `desktop change`: back to local, or to remote for whoever asks.
      if (action.id == "org.freedesktop.systemd1.manage-units" &&
          action.lookup("verb") == "start" &&
          (subject.user == "migueltaibo" || subject.user == "pablotaibo") &&
          (action.lookup("unit") == "remote-play-mode@local.service" ||
           action.lookup("unit") == "remote-play-mode@" + subject.user + ".service")) {
        return polkit.Result.YES;
      }
    });
  '';

  systemd.services.remote-play-detect = {
    description = "Detect a remote wake from tphome before the login screen";
    wantedBy = [ "display-manager.service" ];
    before = [ "display-manager.service" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    # Run again by a rebuild, it would end the remote mode in use.
    restartIfChanged = false;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = detect;
    };
  };

  systemd.services."remote-play-mode@" = {
    description = "Switch between local and remote mode (%i)";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${setMode} %i";
    };
  };

  environment.etc."sddm.conf.d/remote-play.conf".source = "${run}/sddm.conf";

  systemd.user.services.remote-play-session = {
    description = "Remote mode: headless output, monitor and local input off";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    before = [ "sunshine.service" ];
    unitConfig.ConditionPathExists = "${run}/user";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = session;
    };
  };

  systemd.user.services.remote-play-local = {
    description = "Local mode: monitor and local input back on, no headless output";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = localSession;
    };
  };

  systemd.user.services.sunshine = {
    after = [ "remote-play-session.service" ];
    serviceConfig.ExecStart = lib.mkForce (pkgs.writeShellScript "sunshine-start" ''
      if ${isRemote}; then conf=${remoteConf}; else conf=${localConf}; fi
      exec ${config.security.wrapperDir}/sunshine "$conf"
    '');
  };

  systemd.services.remote-play-idle = {
    description = "Shut down a remote boot nobody is using";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = idle;
    };
  };
  systemd.timers.remote-play-idle = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "5min";
      OnUnitActiveSec = "5min";
    };
  };
}
