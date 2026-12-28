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
    # TPCloud's public name, straight here for the tailnet: `local` keeps Cloudflare's other records out.
    address=/cloud.migueltaibo.com/100.117.91.125
    local=/cloud.migueltaibo.com/
  '';

  authorizedKeys = pkgs.writeText "authorized_keys" (builtins.readFile ../../assets/ssh/authorized_keys
    + lib.concatMapStrings (key: ''
      from="100.117.91.125",restrict,command="/home/migueltaibo/.nix-profile/bin/dot-bridge serve" ${key}
    '') (lib.filter (k: k != "") (lib.splitString "\n" (builtins.readFile ../../assets/ssh/tpdot_keys))));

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
    ../../tools/desktop
    ../../tools/mac
    ../../tools/dot-bridge
  ];

  home.packages = with pkgs; [
    dnsmasq
    (callPackage ../../tools/gta6/package.nix { })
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
  # TPDot's key, from this same computer, only reaches tools/dot-bridge.
  home.activation.setupSshKeys = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD mkdir -p "$HOME/.ssh"
    $DRY_RUN_CMD install -m 600 ${authorizedKeys} "$HOME/.ssh/authorized_keys"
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
      # `dotfiles update` waits for this line to stop its bar and ask; sudo's own
      # prompt would be drawn over.
      if [ -z "$DRY_RUN_CMD" ] && ! /usr/bin/sudo -n true 2>/dev/null; then
        echo "sudo: password needed to set up dnsmasq"
      fi
      $DRY_RUN_CMD /usr/bin/sudo -p "" bash -c "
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
