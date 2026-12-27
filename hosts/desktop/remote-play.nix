# Desktop remote gaming: Sunshine (NVENC via CUDA), Tailscale, Wake-on-LAN,
# Tailscale-only SSH and headless remote-play orchestration (DP-4 off, local
# keyboard/mouse off, auto-shutdown after 30 min idle).
{ config, lib, pkgs, pkgsUnstable, ... }:
let
  run = "/run/remote-play";
  machine = "/run/tpcloud-machine"; # TPCloud's Machines reads this computer's mode from its `mode` file
  wakeUrl = "http://192.168.1.160:8770/wake"; # tphome, hosts/tphome/home.nix
  hyprctl = "${config.programs.hyprland.package}/bin/hyprctl";
  jq = "${pkgs.jq}/bin/jq";
  grep = "${pkgs.gnugrep}/bin/grep";

  detect = pkgs.writeShellScript "remote-play-detect" ''
    set -u
    PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.curl pkgs.gnused ]}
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
    echo "remote boot for $user"
  '';

  isRemote = ''[ -e ${run}/user ] && [ "$(cat ${run}/user)" = "$USER" ]'';

  localInputOff = ''
    ${hyprctl} devices -j | ${jq} -r '(.keyboards + .mice)[].name' |
      ${grep} -vE '^(libvirtualhid|hl-virtual-keyboard)' |
      while read -r dev; do ${hyprctl} keyword "device[$dev]:enabled" false >/dev/null; done
  '';

  session = pkgs.writeShellScript "remote-play-session" ''
    ${isRemote} || exit 0
    ${hyprctl} output create headless REMOTE
    ${hyprctl} keyword monitor REMOTE,1920x1080@60,0x0,1
    ${hyprctl} keyword monitor DP-4,disable
    ${localInputOff}
  '';

  stream = pkgs.writeShellScript "remote-play-stream" ''
    ${isRemote} || exit 0
    w=''${SUNSHINE_CLIENT_WIDTH:-1920}
    h=''${SUNSHINE_CLIENT_HEIGHT:-1080}
    fps=''${SUNSHINE_CLIENT_FPS:-60}
    ${hyprctl} keyword monitor "REMOTE,''${w}x''${h}@''${fps},0x0,1"
    ${hyprctl} keyword monitor DP-4,disable
    ${localInputOff}
  '';

  idle = pkgs.writeShellScript "remote-play-idle" ''
    PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.gawk pkgs.iproute2 pkgs.procps config.systemd.package ]}
    [ -e ${run}/user ] || exit 0
    now=$(date +%s)
    # An open SSH connection or a running Claude (e.g. detached in tmux) counts as use.
    if [ -n "$(ss -Htn state established 'sport = :22')" ] || pgrep -x '\.claude-wrapped|claude' >/dev/null; then
      echo "$now" > ${run}/active
      exit 0
    fi
    since=$(( now - $(cut -d. -f1 /proc/uptime) ))
    last=$(journalctl -b -q _SYSTEMD_USER_UNIT=sunshine.service -o short-unix \
      -g 'CLIENT (CONNECTED|DISCONNECTED)' | tail -n 1)
    case "$last" in
      *"CLIENT CONNECTED"*) exit 0 ;;
      *"CLIENT DISCONNECTED"*) since=$(echo "$last" | awk '{ print int($1) }') ;;
    esac
    active=$(cat ${run}/active 2>/dev/null || echo 0)
    [ "$active" -gt "$since" ] && since=$active
    if [ $((now - since)) -ge 1800 ]; then
      echo "remote mode idle for 30 min: shutting down"
      systemctl poweroff
    fi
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

  security.polkit.extraConfig = ''
    polkit.addRule(function (action, subject) {
      if (action.id.indexOf("org.freedesktop.login1.power-off") == 0 &&
          subject.user == "migueltaibo") {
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
