{ pkgs, lib, pkgsUnstable, ... }: {
  imports = [
    ../../modules/home/shell.nix
    ../../modules/home/starship.nix
    ../../modules/home/editors/nvim.nix
    ../../modules/home/fastfetch.nix
    ../../modules/home/antigravity.nix
  ];

  home.username = "migueltaibo";
  home.homeDirectory = "/home/migueltaibo";
  home.stateVersion = "25.11";

  programs.git = {
    enable = true;
    settings = {
      user.name = "Miguel Taibo";
      user.email = "dev@migueltaibo.com";
      init.defaultBranch = "main";
    };
  };

  programs.gh.enable = true;

  # fastfetch shows a white Raspberry Pi logo instead of the NixOS snowflake,
  # drawn from the Nerd Font glyph so it matches the snowflake's style.
  programs.fastfetch.settings.logo.source = lib.mkForce (pkgs.runCommand "raspberry-pi-logo.png"
    { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
      magick -background none -fill white -pointsize 480 \
        -font ${pkgs.nerd-fonts.symbols-only}/share/fonts/truetype/NerdFonts/Symbols/SymbolsNerdFont-Regular.ttf \
        label:$'' -trim -gravity center -extent 512x512 $out
    '');

  home.packages = with pkgs; [
    eza
    bat
    docker-compose
    pkgs.opencode
    pkgs.dnsmasq
    # `wol desktop [user]`: wakes the desktop from anywhere
    # (`ssh tphome ~/.nix-profile/bin/wol desktop pablo`; non-interactive SSH
    # has no Home Manager PATH here) in remote mode: it logs that user in on
    # its own, with the monitor and the local keyboard and mouse off
    # (modules/nixos/desktop/remote-play.nix). The desktop reads the record
    # from remote-play-wake below; each record is used once, within 10 min.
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
    valgrind
    pkgsUnstable.claude-code
    pkgsUnstable.antigravity-cli
  ];

  # Serves the last `wol` record (`<user> <unix time>`) read-only on the LAN, at
  # http://192.168.1.160:8770/wake, for the desktop to read before its login screen.
  systemd.user.services.remote-play-wake = {
    Unit.Description = "Remote-play wake record for the desktop";
    Service = {
      ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p %h/.local/state/remote-play";
      ExecStart = "${pkgs.python3}/bin/python3 -m http.server 8770 --bind 192.168.1.160 --directory %h/.local/state/remote-play";
      # Also retries until the LAN address is up after a boot.
      Restart = "always";
      RestartSec = 5;
    };
    Install.WantedBy = [ "default.target" ];
  };

  home.file.".hushlogin".text = "";
  home.file.".config/opencode/opencode.json".source = ../../assets/opencode/opencode.json;
  home.file.".config/zsh/.zshrc".source = ../../assets/zsh/.zshrc;

  programs.zsh.shellAliases = {
    update       = lib.mkForce "home-manager switch --flake ~/dotfiles#tphome";
    tphome-up    = "~/dotfiles/scripts/tphome-docker.sh up";
    tphome-down  = "~/dotfiles/scripts/tphome-docker.sh down";
    tphome-logs  = "~/dotfiles/scripts/tphome-docker.sh logs";
    tphome-ps    = "~/dotfiles/scripts/tphome-docker.sh ps";
    tphome-rebuild = "~/dotfiles/scripts/tphome-docker.sh rebuild";
  };

  programs.home-manager.enable = true;

  home.activation.setupKittyTerminfo = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    mkdir -p "$HOME/.terminfo/x"
    $DRY_RUN_CMD ${pkgs.ncurses}/bin/tic -x -o "$HOME/.terminfo" ${../../assets/kitty/xterm-kitty.terminfo}
  '';

  home.activation.setupSshKeys = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    mkdir -p "$HOME/.ssh"
    $DRY_RUN_CMD ${pkgs.curl}/bin/curl -fsSL https://github.com/mtaibo.keys -o "$HOME/.ssh/authorized_keys"
    $DRY_RUN_CMD chmod 600 "$HOME/.ssh/authorized_keys"
  '';

  home.activation.suppressMotd = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD sudo -n bash -c 'printf "PrintMotd no\n" > /etc/ssh/sshd_config.d/99-no-motd.conf' 2>/dev/null || true
    $DRY_RUN_CMD sudo -n truncate -s 0 /etc/motd 2>/dev/null || true
  '';

  home.activation.setupDnsmasq = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if /usr/bin/systemctl is-active --quiet dnsmasq 2>/dev/null; then
      echo "setupDnsmasq: dnsmasq already active, skipping"
    else
      $DRY_RUN_CMD /usr/bin/sudo bash -c '
      mkdir -p /etc/dnsmasq.d /run/dnsmasq
      ln -sf ${pkgs.dnsmasq}/bin/dnsmasq /usr/local/bin/dnsmasq
      printf "%s\n" \
        "interface=tailscale0" \
        "bind-dynamic" \
        "domain-needed" \
        "bogus-priv" \
        "no-hosts" \
        "no-resolv" \
        "server=1.1.1.1" \
        "server=8.8.8.8" \
        "address=/tp.home/100.117.91.125" > /etc/dnsmasq.d/tphome.conf
      printf "%s\n" \
        "[Unit]" \
        "Description=dnsmasq DNS forwarder" \
        "After=tailscaled.service network-online.target" \
        "Wants=network-online.target" \
        "" \
        "[Service]" \
        "Type=simple" \
        "ExecStartPre=/usr/local/bin/dnsmasq --test -C /etc/dnsmasq.d/tphome.conf" \
        "ExecStart=/usr/local/bin/dnsmasq -k -C /etc/dnsmasq.d/tphome.conf" \
        "ExecReload=/bin/kill -HUP \$MAINPID" \
        "Restart=on-failure" \
        "RestartSec=5" \
        "" \
        "[Install]" \
        "WantedBy=multi-user.target" > /etc/systemd/system/dnsmasq.service
      systemctl daemon-reload
      systemctl enable dnsmasq
      systemctl restart dnsmasq
      '
    fi
  '';
}
