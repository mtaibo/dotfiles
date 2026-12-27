# Standalone Home Manager for the Raspberry Pi 5 home server (`tphome`).
{ pkgs, lib, ... }:
let
  dnsmasqConf = pkgs.writeText "tphome-dnsmasq.conf" ''
    interface=tailscale0
    bind-dynamic
    domain-needed
    bogus-priv
    no-hosts
    no-resolv
    server=1.1.1.1
    server=8.8.8.8
    address=/tp.home/100.117.91.125
  '';

  dnsmasqService = pkgs.writeText "dnsmasq.service" ''
    [Unit]
    Description=dnsmasq DNS forwarder
    After=tailscaled.service network-online.target
    Wants=network-online.target

    [Service]
    Type=simple
    ExecStartPre=/usr/local/bin/dnsmasq --test -C /etc/dnsmasq.d/tphome.conf
    ExecStart=/usr/local/bin/dnsmasq -k -C /etc/dnsmasq.d/tphome.conf
    ExecReload=/bin/kill -HUP $MAINPID
    Restart=on-failure
    RestartSec=5

    [Install]
    WantedBy=multi-user.target
  '';
in {
  imports = [
    ../../modules/home/base.nix
  ];

  home.packages = with pkgs; [
    dnsmasq
    # `wol desktop [user]`: wakes the desktop in remote mode from anywhere via
    # `ssh tphome ~/.nix-profile/bin/wol desktop [miguel|pablo]`.
    (pkgs.writeShellScriptBin "wol" ''
      set -eu
      usage() { echo "usage: wol [desktop] [miguel|pablo]" >&2; exit 2; }
      case "''${1:-desktop}" in
        desktop) mac=74:56:3c:2b:f6:5a ;;
        *) usage ;;
      esac
      case "''${2:-miguel}" in
        miguel|migueltaibo) user=migueltaibo ;;
        pablo|pablotaibo) user=pablotaibo ;;
        *) usage ;;
      esac
      state="$HOME/.local/state/remote-play"
      mkdir -p "$state"
      printf '%s %s\n' "$user" "$(date +%s)" > "$state/wake.tmp"
      mv "$state/wake.tmp" "$state/wake"
      ${pkgs.wakeonlan}/bin/wakeonlan -i 192.168.1.255 "$mac"
    '')
    # `desktop on [miguel|pablo]` / `status`: wakes the desktop and waits for its SSH.
    (pkgs.writeShellScriptBin "desktop" ''
      set -u
      up() { ${pkgs.coreutils}/bin/timeout 2 ${pkgs.bash}/bin/bash -c ': < /dev/tcp/100.72.243.69/22' 2>/dev/null; }
      case "''${1:-status}" in
        on)
          if up; then echo "El sobremesa ya está encendido."; exit 0; fi
          "$HOME/.nix-profile/bin/wol" desktop "''${2:-miguel}" >/dev/null || exit 1
          printf "Encendiendo el sobremesa"
          for _ in $(seq 60); do
            if up; then printf "\nListo: ya puedes entrar por SSH.\n"; exit 0; fi
            printf "."; sleep 3
          done
          printf "\nNo responde tras 3 min.\n"; exit 1 ;;
        status)
          if up; then echo "Encendido."; else echo "Apagado (o sin conexión)."; fi ;;
        *) echo "uso: desktop on [miguel|pablo] | status" >&2; exit 2 ;;
      esac
    '')
  ];

  # Serves the last `wol` record read-only on the LAN for the desktop before SDDM.
  systemd.user.services.remote-play-wake = {
    Unit.Description = "Remote-play wake record for the desktop";
    Service = {
      ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p %h/.local/state/remote-play";
      ExecStart = "${pkgs.python3}/bin/python3 -m http.server 8770 --bind 192.168.1.160 --directory %h/.local/state/remote-play";
      Restart = "always";
      RestartSec = 5;
    };
    Install.WantedBy = [ "default.target" ];
  };

  # Install Kitty's compiled terminfo directly from nixpkgs (no static terminfo file).
  home.file.".terminfo/x/xterm-kitty".source = "${pkgs.kitty.terminfo}/share/terminfo/x/xterm-kitty";

  # Deterministic SSH authorized_keys from the repo (works offline, matches desktop).
  home.activation.setupSshKeys = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD mkdir -p "$HOME/.ssh"
    $DRY_RUN_CMD install -m 600 ${../../assets/ssh/authorized_keys} "$HOME/.ssh/authorized_keys"
  '';

  home.activation.suppressMotd = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD sudo -n bash -c 'printf "PrintMotd no\n" > /etc/ssh/sshd_config.d/99-no-motd.conf' 2>/dev/null || true
    $DRY_RUN_CMD sudo -n truncate -s 0 /etc/motd 2>/dev/null || true
  '';

  # Point /usr/local/bin/dnsmasq at ~/.nix-profile/bin/dnsmasq (survives GC and
  # upgrades) and only invoke sudo when config/unit/link actually changed.
  home.activation.setupDnsmasq = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    target="$HOME/.nix-profile/bin/dnsmasq"
    if [ "$(readlink /usr/local/bin/dnsmasq 2>/dev/null || true)" = "$target" ] \
      && cmp -s ${dnsmasqConf} /etc/dnsmasq.d/tphome.conf 2>/dev/null \
      && cmp -s ${dnsmasqService} /etc/systemd/system/dnsmasq.service 2>/dev/null \
      && /usr/bin/systemctl is-active --quiet dnsmasq 2>/dev/null; then
      echo "setupDnsmasq: up to date"
    else
      $DRY_RUN_CMD /usr/bin/sudo bash -c "
        mkdir -p /etc/dnsmasq.d /run/dnsmasq
        ln -sf '$target' /usr/local/bin/dnsmasq
        install -m 644 ${dnsmasqConf} /etc/dnsmasq.d/tphome.conf
        install -m 644 ${dnsmasqService} /etc/systemd/system/dnsmasq.service
        systemctl daemon-reload
        systemctl enable dnsmasq
        systemctl restart dnsmasq
      "
    fi
  '';
}
