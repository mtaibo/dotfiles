# Games at full power on the laptop. Measured live on 2026-12-08 with
# Fortnite in NixOS EAC (brain: projects/dotfiles/eac-fortnite.md):
# - the RTX 3060 sat at 92-94 % pinned to an 80 W limit (its driver allows
#   105 W): without the patched acer-wmi (acer-turbo.nix, unsigned, so left
#   out of the eac boot) the laptop stays in Acer's balanced mode;
# - Hyprland composited on the Intel card while the HDMI port is wired to
#   the NVIDIA one, copying every frame across and back (~58 % of a core).
{ config, lib, pkgs, ... }:
let
  prime = config.hardware.nvidia.prime;
  ppd = "${config.services.power-profiles-daemon.package}/bin/powerprofilesctl";

  # "PCI:1:0:0" (decimal, as gpu.nix writes it) -> "0000:01:00.0" (sysfs).
  sysfsBus = id:
    let
      p = lib.splitString ":" id;
      hex2 = n: lib.fixedWidthString 2 "0" (lib.toLower (lib.toHexString (lib.toInt n)));
    in "0000:${hex2 (builtins.elemAt p 1)}:${hex2 (builtins.elemAt p 2)}.${builtins.elemAt p 3}";
in lib.mkMerge [
  {
    # While a game runs (gamemode), Acer's "performance" profile: what
    # PredatorSense calls Turbo, with a higher GPU power limit and fans.
    # Back to balanced when it ends. Works on both boots: the normal one's
    # patched acer-wmi and the eac one's (below) both offer the profiles.
    dotfiles.gamemode.start = [ "${ppd} set performance" ];
    dotfiles.gamemode.end = [ "${ppd} set balanced" ];

    # Bazzite's own (signed) acer_wmi knows the Predator Sense v4 calls this
    # model answers, behind this option: platform profiles and fan readings.
    specialisation.eac.configuration.boot.extraModprobeConfig = ''
      options acer_wmi predator_v4=1
    '';
  }

  (lib.mkIf prime.offload.enable {
    # Dynamic Boost: nvidia-powerd moves up to ~25 W from the CPU to the GPU
    # when a game leans on the GPU.
    hardware.nvidia.dynamicBoost.enable = true;

    # Stable names for the two cards (cardN numbers can swap between boots).
    # Aquamarine's list is split on ":", so by-path names (which have
    # colons) can't be used.
    services.udev.extraRules = ''
      SUBSYSTEM=="drm", KERNEL=="card[0-9]*", KERNELS=="${sysfsBus prime.nvidiaBusId}", SYMLINK+="dri/nvidia-dgpu"
      SUBSYSTEM=="drm", KERNEL=="card[0-9]*", KERNELS=="${sysfsBus prime.intelBusId}", SYMLINK+="dri/intel-igpu"
    '';

    # Hyprland renders on the NVIDIA card, the one the HDMI port (the only
    # screen in use) hangs off, so frames no longer cross between cards.
    # The Intel card stays listed for the laptop panel when it comes back.
    home-manager.sharedModules = [{
      wayland.windowManager.hyprland.settings.env = [
        "AQ_DRM_DEVICES,/dev/dri/nvidia-dgpu:/dev/dri/intel-igpu"
      ];
    }];
  })
]
