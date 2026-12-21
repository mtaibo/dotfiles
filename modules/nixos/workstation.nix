# Everything the NixOS machines (desktop, laptop) share: users, Hyprland,
# Secure Boot, audio, printing… Each host adds its hardware on top.
{ config, lib, pkgs, inputs, options, ... }:
let
  people = {
    migueltaibo = { description = "Miguel Taibo"; uid = 1000; };
    pablotaibo = { description = "Pablo Taibo"; uid = 1001; };
  };
in {
  imports = [
    ./boot.nix
    ./networking.nix
    ./desktop/hyprland.nix
    ./desktop/stylix.nix
    ./desktop/greeter.nix
    ./desktop/steam.nix
    ./desktop/mouse-reset.nix
    inputs.lanzaboote.nixosModules.lanzaboote
  ];

  system.stateVersion = "25.11";

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nixpkgs.config.allowUnfree = true;

  programs.claude-desktop.enable = true;

  # Lets dynamically linked binaries built for generic Linux run as-is
  # (e.g. the native helper VS Code extensions like Claude Code ship).
  programs.nix-ld.enable = true;
  # Graphical ones too: the TPCloud app (from tpcloud's /get, Rust + iced) loads
  # Wayland, xkbcommon, Vulkan/GL and X11 when it starts; without them it stops
  # with «NoWaylandLib». nix-ld's defaults are kept, these are added.
  programs.nix-ld.libraries = options.programs.nix-ld.libraries.default ++ (with pkgs; [
    wayland
    libxkbcommon
    vulkan-loader
    libGL
    xorg.libX11
    xorg.libXcursor
    xorg.libXrandr
    xorg.libXi
    fontconfig
    freetype
  ]);

  time.timeZone = "Europe/Madrid";
  i18n.defaultLocale = "es_ES.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "es_ES.UTF-8";
    LC_IDENTIFICATION = "es_ES.UTF-8";
    LC_MEASUREMENT = "es_ES.UTF-8";
    LC_MONETARY = "es_ES.UTF-8";
    LC_NAME = "es_ES.UTF-8";
    LC_NUMERIC = "es_ES.UTF-8";
    LC_PAPER = "es_ES.UTF-8";
    LC_TELEPHONE = "es_ES.UTF-8";
    LC_TIME = "es_ES.UTF-8";
  };
  console.keyMap = "es";

  # Every user gets the same account and the same setup (modules/home plus
  # the desktop modules); only the name changes. Login: SDDM, ←/→ picks one.
  users.users = lib.mapAttrs (_: { description, uid }: {
    isNormalUser = true;
    inherit description uid;
    extraGroups = [ "networkmanager" "wheel" "gamemode" ];
    shell = pkgs.zsh;
  }) people;
  home-manager.users = lib.mapAttrs (_: _: {
    imports = [ ../home ../home/desktop ];
  }) people;
  dotfiles.steam.users = lib.mapAttrs (_: p: p.uid) people;
  programs.zsh.enable = true;

  programs.neovim = {
    enable = true;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;
  };
  programs.git = {
    enable = true;
    config = {
      user.name = "Miguel Taibo";
      user.email = "miguel.taibo@icloud.com";
      init.defaultBranch = "main";
    };
  };

  virtualisation.docker.enable = true;

  fonts.packages = with pkgs; [
    nerd-fonts.fira-code
  ];

  environment.systemPackages = with pkgs; [
    neovim
    git
    gh
    docker-client
    docker-compose
    cifs-utils
    python3
    # Minecraft Java launcher (Microsoft login, brings its own Java per version).
    prismlauncher
  ];

  # TPCloud's gateway (Caddy on the Pi) signs cloud.local with its own local
  # CA. Trusting its root (public certificate only, valid until 2036) lets
  # the brain MCP and anything else reach TPCloud over the LAN when the public
  # address is unreachable (e.g. ISPs blocking Cloudflare IP ranges). Node
  # programs like Claude Code ship their own CA list and ignore the system's
  # unless NODE_EXTRA_CA_CERTS points at it.
  security.pki.certificateFiles = [ ../../assets/certs/tpcloud-root.crt ];
  environment.variables.NODE_EXTRA_CA_CERTS = "/etc/ssl/certs/ca-certificates.crt";

  # Binaries installed outside Nix (tpcloud's installer puts it here).
  environment.extraInit = ''export PATH="$PATH:/usr/local/bin"'';

  hardware.graphics = {
    enable = true;
    enable32Bit = true;
  };

  # The G502 Lightspeed's hi-res wheel makes libinput drop the first notch
  # after a change of direction; scroll with the plain wheel events instead.
  environment.etc."libinput/local-overrides.quirks".text = ''
    [Logitech G502 Lightspeed]
    MatchVendor=0x046D
    MatchProduct=0x407F
    AttrEventCode=-REL_WHEEL_HI_RES;-REL_HWHEEL_HI_RES;
  '';

  hardware.bluetooth.enable = true;
  services.blueman.enable = true;

  services.printing.enable = true;
  # The ET-2850 has no IPP-over-USB interface and no PPD exists for it (the
  # ET-2840 one printed blank pages), so it is used driverless over the network.
  services.avahi = {
    enable = true;
    nssmdns4 = true;
  };
  hardware.printers = {
    ensurePrinters = [
      {
        name = "Epson_ET-2850";
        deviceUri = "ipp://EPSONACE025.local:631/ipp/print";
        model = "everywhere";
      }
    ];
    ensureDefaultPrinter = "Epson_ET-2850";
  };
  # lpadmin resolves the .local name over mDNS, which fails while avahi has not
  # discovered the printer yet (right after boot or a switch, or if it is
  # asleep): wait for the name to resolve and keep retrying instead of failing
  # the whole switch.
  systemd.services.ensure-printers = {
    after = [ "avahi-daemon.service" "network-online.target" ];
    wants = [ "network-online.target" ];
    path = [ pkgs.glibc.getent ];
    serviceConfig = {
      ExecStartPre = "${pkgs.bash}/bin/bash -c 'for i in $(seq 30); do getent hosts EPSONACE025.local && exit 0; sleep 2; done; exit 1'";
      Restart = "on-failure";
      RestartSec = 10;
    };
    unitConfig.StartLimitIntervalSec = 0;
  };
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };
}
