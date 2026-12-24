{ config, inputs, lib, pkgs, ... }:
let
  # Remote mode (brain: projects/dotfiles/remote-gaming-plan.md): when tphome woke
  # the desktop (`wol desktop [user]`), it logs that user in on its own, streams
  # a headless output instead of the monitor and ignores the local keyboard and
  # mouse. A normal boot (power button) never enters it. Lives in /run, so it
  # ends with the next reboot.
  run = "/run/remote-play";
  wakeUrl = "http://192.168.1.160:8770/wake"; # tphome, hosts/tphome/home.nix
  hyprctl = "${config.programs.hyprland.package}/bin/hyprctl";
  jq = "${pkgs.jq}/bin/jq";

  # Before the login screen: did tphome just wake us? A record is used once
  # (the last one used is kept in /var/lib/remote-play) and only within 10 min.
  detect = pkgs.writeShellScript "remote-play-detect" ''
    set -u
    PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.curl pkgs.gnused ]}
    mkdir -p ${run} /var/lib/remote-play
    rm -f ${run}/user
    : > ${run}/sddm.conf
    # Any HTTP answer (even 404) means tphome is up: stop waiting.
    for _ in $(seq 10); do
      code=$(curl -sS -D ${run}/headers -o ${run}/wake -w '%{http_code}' --max-time 1 ${wakeUrl} 2>/dev/null)
      [ "$code" != 000 ] && break
      sleep 1
    done
    [ "$code" = 200 ] || exit 0
    read -r user time < ${run}/wake || exit 0
    case "$user" in migueltaibo|pablotaibo) ;; *) exit 0 ;; esac
    case "$time" in "" | *[!0-9]*) exit 0 ;; esac
    # tphome's clock, from its answer: this early ours isn't synchronised yet
    # (it was an hour ahead, so every record looked too old).
    sent=$(sed -n 's/^[Dd]ate: *//p' ${run}/headers | tr -d '\r')
    [ -n "$sent" ] && now=$(date -d "$sent" +%s) || exit 0
    last=$(cat /var/lib/remote-play/last 2>/dev/null || echo 0)
    [ "$time" != "$last" ] || exit 0
    [ $((now - time)) -le 600 ] && [ $((time - now)) -le 60 ] || exit 0
    echo "$time" > /var/lib/remote-play/last
    echo "$user" > ${run}/user
    printf '[Autologin]\nUser=%s\nSession=hyprland.desktop\n' "$user" > ${run}/sddm.conf
    echo "remote boot for $user"
  '';

  # Is this graphical session the remote one?
  isRemote = ''[ -e ${run}/user ] && [ "$(cat ${run}/user)" = "$USER" ]'';

  # Disables every keyboard and mouse but Sunshine's virtual ones (and other
  # virtual keyboards apps create). Run again on each stream, for devices
  # plugged in meanwhile.
  localInputOff = ''
    ${hyprctl} devices -j | ${jq} -r '(.keyboards + .mice)[].name' |
      grep -vE '^(libvirtualhid|hl-virtual-keyboard)' |
      while read -r dev; do ${hyprctl} keyword "device[$dev]:enabled" false >/dev/null; done
  '';

  # Start of the remote session: a headless output, the monitor off, local input off.
  session = pkgs.writeShellScript "remote-play-session" ''
    ${isRemote} || exit 0
    ${hyprctl} output create headless REMOTE
    ${hyprctl} keyword monitor REMOTE,1920x1080@60,0x0,1
    ${hyprctl} keyword monitor DP-4,disable
    ${localInputOff}
  '';

  # Sunshine runs this before each stream: the headless output takes the
  # client's size and refresh rate.
  stream = pkgs.writeShellScript "remote-play-stream" ''
    ${isRemote} || exit 0
    ${hyprctl} keyword monitor "REMOTE,''${SUNSHINE_CLIENT_WIDTH}x''${SUNSHINE_CLIENT_HEIGHT}@''${SUNSHINE_CLIENT_FPS},0x0,1"
    ${hyprctl} keyword monitor DP-4,disable
    ${localInputOff}
  '';

  # Remote mode with no Moonlight client for 30 min (since boot or since the
  # last disconnect): shut down.
  idle = pkgs.writeShellScript "remote-play-idle" ''
    PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.gawk config.systemd.package ]}
    [ -e ${run}/user ] || exit 0
    now=$(date +%s)
    since=$(( now - $(cut -d. -f1 /proc/uptime) ))
    last=$(journalctl -b -q _SYSTEMD_USER_UNIT=sunshine.service -o short-unix \
      -g 'CLIENT (CONNECTED|DISCONNECTED)' | tail -n 1)
    case "$last" in
      *"CLIENT CONNECTED"*) exit 0 ;;
      *"CLIENT DISCONNECTED"*) since=$(echo "$last" | awk '{ print int($1) }') ;;
    esac
    if [ $((now - since)) -ge 1800 ]; then
      echo "remote mode idle for 30 min: shutting down"
      systemctl poweroff
    fi
  '';

  sunshineFormat = pkgs.formats.keyValue { };
  sunshineSettings = config.services.sunshine.settings;
  localConf = sunshineFormat.generate "sunshine.conf" sunshineSettings;
  # Remote mode captures the headless output with wlr-screencopy (KMS only sees
  # real connectors); with DP-4 off it is output 0.
  remoteConf = sunshineFormat.generate "sunshine-remote.conf" (sunshineSettings // {
    capture = "wlr";
    output_name = "0";
    global_prep_cmd = builtins.toJSON [ { do = "${stream}"; undo = ""; } ];
  });
in {
  # Tailscale: the Mac reaches Sunshine at `desktop` (MagicDNS) without opening
  # router ports. First time, on the desktop: `sudo tailscale up`.
  services.tailscale = {
    enable = true;
    # From unstable: 25.11 ships 1.90.9, which the admin console flags as
    # out of date (unstable has 1.106.x).
    package = inputs.nixpkgs-unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system}.tailscale;
    # UDP 41641, so peers can connect directly instead of through a DERP relay.
    openFirewall = true;
  };

  # Wake-on-LAN on the onboard RTL8125 (also needs ErP off and Wake on LAN / PME
  # on in the BIOS). MAC 74:56:3c:2b:f6:5a, used by `wol` on tphome.
  networking.interfaces.enp4s0.wakeOnLan.enable = true;

  # SSH only over Tailscale, keys only (the ones on github.com/mtaibo.keys):
  # `desktop off` from the Mac.
  services.openssh = {
    enable = true;
    openFirewall = false;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 22 ];
  users.users.migueltaibo.openssh.authorizedKeys.keyFiles = [ ../../../assets/ssh/authorized_keys ];

  # Shutting down over SSH isn't an active local session, so polkit would ask
  # for a password: let migueltaibo do it (and with Pablo logged in).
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
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = detect;
    };
  };

  # SDDM reads /etc/sddm.conf.d too: autologin only when remote-play-detect
  # wrote it (an empty file otherwise).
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

  # Sunshine picks its configuration at start: the remote one in remote mode.
  systemd.user.services.sunshine = {
    after = [ "remote-play-session.service" ];
    serviceConfig.ExecStart = lib.mkForce (pkgs.writeShellScript "sunshine-start" ''
      if ${isRemote}; then conf=${remoteConf}; else conf=${localConf}; fi
      exec ${config.security.wrapperDir}/sunshine "$conf"
    '');
  };

  systemd.services.remote-play-idle = {
    description = "Shut down a remote boot nobody is streaming from";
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
