{ inputs, pkgs, ... }:
let
  unstable = import inputs.nixpkgs-unstable {
    system = pkgs.stdenv.hostPlatform.system;
    config.allowUnfree = true;
  };
in {
  # Game streaming host: Moonlight clients (Mac, living room TV) connect here.
  # Encodes with the RTX 4070's NVENC. Pair a client at https://localhost:47990.
  services.sunshine = {
    enable = true;
    # Unstable: 25.11's build has GHSA-fp6g-27w5-489j. With CUDA, so NVENC can
    # load the driver's libcuda (the capSysAdmin wrapper ignores
    # LD_LIBRARY_PATH, and the default build fell back to libx264 on the CPU).
    # CUDA only for Sunshine, not for its dependencies. Heavy first build
    # (~1.2 GB of CUDA): don't run it while playing.
    package = unstable.sunshine.override {
      cudaSupport = true;
      cudaPackages = unstable.cudaPackages;
    };
    # Starts with the graphical session (needs a logged-in Hyprland session).
    autoStart = true;
    # KMS capture needs CAP_SYS_ADMIN.
    capSysAdmin = true;
    # Capture with KMS straight away. Left to probe, Sunshine tries the
    # xdg portal: Hyprland has no RemoteDesktop portal, so it falls back to
    # ScreenCast, which pops up a screen picker and hangs until someone answers.
    settings.capture = "kms";
    # The web UI blocks (CSRF) any origin but localhost: let the Mac pair
    # clients at https://desktop:47990 over Tailscale.
    settings.csrf_allowed_origins = "https://desktop:47990,https://100.72.243.69:47990";
    # TCP 47984/47989/47990/48010, UDP 47998-48000 and 48002/48010.
    openFirewall = true;
    applications.apps = [
      {
        name = "Desktop";
        image-path = "desktop.png";
      }
      {
        name = "GTA VI";
        # `run` stays in the foreground while the game's systemd unit runs;
        # quitting the app in Moonlight stops the game gently and saves.
        cmd = "/run/current-system/sw/bin/gta6 run";
        auto-detach = "false";
      }
      {
        # Shuts the desktop down from Moonlight (also how a remote session ends).
        name = "Apagar";
        detached = [ "/run/current-system/sw/bin/systemctl poweroff" ];
      }
    ];
  };
}
