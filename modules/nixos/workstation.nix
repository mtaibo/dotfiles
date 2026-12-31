# Base NixOS workstation shared by desktop and laptop: users, Hyprland,
# Stylix, Secure Boot, Steam, audio, printing and Docker.
# Each host layers its own hardware and services under hosts/<name>/.
{ lib, pkgs, inputs, options, ... }:
let
  people = {
    migueltaibo = { description = "Miguel Taibo"; uid = 1000; };
    pablotaibo = { description = "Pablo Taibo"; uid = 1001; };
  };
in {
  imports = [
    ./boot.nix
    ./gui/hyprland.nix
    ./gui/stylix.nix
    ./gui/greeter.nix
    ./gui/peripherals.nix
    ./gaming/steam.nix
    inputs.lanzaboote.nixosModules.lanzaboote
    inputs.claude-desktop.nixosModules.default
  ];

  system.stateVersion = "25.11";

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nixpkgs.config.allowUnfree = true;

  networking.networkmanager.enable = true;

  # Compressed RAM swap keeps 16 GB hosts (laptop) from OOMing in heavy games
  # while costing nothing when unused on 32 GB hosts.
  zramSwap.enable = true;

  programs.claude-desktop.enable = true;

  # Lets dynamically linked binaries built for generic Linux run as-is,
  # including the native TPCloud GUI client (Rust + iced).
  programs.nix-ld.enable = true;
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

  users.users = lib.mapAttrs (_: { description, uid }: {
    isNormalUser = true;
    inherit description uid;
    extraGroups = [ "networkmanager" "wheel" "gamemode" ];
    shell = pkgs.zsh;
  }) people;

  # Both accounts share the graphical desktop, browser, terminal, OBS, Cider,
  # TPCloud and games; university dev toolchains and full Neovim IDE are for
  # migueltaibo only.
  home-manager.users = {
    migueltaibo.imports = [ ../home ../home/dev.nix ../home/desktop ../home/browsers/password-managers.nix ../home/thunderbird.nix ../../tools/keys ];
    pablotaibo = {
      imports = [ ../home ../home/desktop ];
      dotfiles.nvim.ide = false;
    };
  };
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
      user.email = "dev@migueltaibo.com";
      init.defaultBranch = "main";
    };
  };

  # 1Password's app and `op`; system authentication (polkit) only for Miguel.
  programs._1password.enable = true;
  programs._1password-gui = {
    enable = true;
    polkitPolicyOwners = [ "migueltaibo" ];
  };

  virtualisation.docker.enable = true;

  environment.systemPackages = with pkgs; [
    gh
    docker-client
    docker-compose
    python3
    prismlauncher
  ];

  # Trust TPCloud's local root CA (for LAN access to cloud.local) and point
  # Node runtimes (Claude Code, etc.) at the system bundle.
  security.pki.certificateFiles = [ ../../assets/certs/tpcloud-root.crt ];
  environment.variables.NODE_EXTRA_CA_CERTS = "/etc/ssl/certs/ca-certificates.crt";

  # Binaries installed outside Nix (tpcloud's installer puts it here).
  environment.extraInit = ''export PATH="$PATH:/usr/local/bin"'';

  hardware.graphics = {
    enable = true;
    enable32Bit = true;
  };

  hardware.bluetooth.enable = true;
  services.blueman.enable = true;

  services.printing.enable = true;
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
  # Wait briefly for mDNS discovery after boot/switch, but stop retrying after a
  # few attempts so the laptop doesn't burn battery polling off the home LAN.
  systemd.services.ensure-printers = {
    after = [ "avahi-daemon.service" "network-online.target" ];
    wants = [ "network-online.target" ];
    path = [ pkgs.glibc.getent ];
    serviceConfig = {
      ExecStartPre = "${pkgs.bash}/bin/bash -c 'for i in $(seq 15); do getent hosts EPSONACE025.local && exit 0; sleep 2; done; exit 1'";
      Restart = "on-failure";
      RestartSec = 10;
    };
    unitConfig = {
      StartLimitIntervalSec = 120;
      StartLimitBurst = 3;
    };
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
