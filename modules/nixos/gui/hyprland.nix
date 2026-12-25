{ config, lib, pkgs, ... }: {
  programs.hyprland = {
    enable = true;
    xwayland.enable = true;
  };

  # Installs hyprlock and its PAM service so it can check the password.
  programs.hyprlock.enable = true;
  # ...which also turns hypridle on by default. No idle locking or screen
  # blanking wanted, and without a config it just crashed on every login.
  services.hypridle.enable = lib.mkForce false;

  # Cap user service stop timeouts so hanging FUSE portals cannot stall reboots.
  systemd.user.services.xdg-document-portal.serviceConfig.TimeoutStopSec = "5s";
  systemd.user.extraConfig = "DefaultTimeoutStopSec=10s";

  environment.sessionVariables = {
    NIXOS_OZONE_WL = "1";
    MOZ_ENABLE_WAYLAND = "1";
    XCURSOR_THEME = config.stylix.cursor.name;
    XCURSOR_SIZE = toString config.stylix.cursor.size;
  };

  environment.systemPackages = with pkgs; [
    libnotify
    wl-clipboard
  ];
}
