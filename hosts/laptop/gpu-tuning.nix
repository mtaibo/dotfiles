# Hybrid GPU tuning for the laptop: NVIDIA Dynamic Boost and stable DRM device
# symlinks so Hyprland composites directly on the NVIDIA card that drives HDMI.
{ config, lib, ... }:
let
  prime = config.hardware.nvidia.prime;
  igpuBusId = if prime.intelBusId != "" then prime.intelBusId else prime.amdgpuBusId;

  # "PCI:1:0:0" (decimal) -> "0000:01:00.0" (sysfs).
  sysfsBus = id:
    let
      p = lib.splitString ":" id;
      hex2 = n: lib.fixedWidthString 2 "0" (lib.toLower (lib.toHexString (lib.toInt n)));
    in "0000:${hex2 (builtins.elemAt p 1)}:${hex2 (builtins.elemAt p 2)}.${builtins.elemAt p 3}";
in lib.mkIf prime.offload.enable {
  hardware.nvidia.dynamicBoost.enable = true;

  services.udev.extraRules = ''
    SUBSYSTEM=="drm", KERNEL=="card[0-9]*", KERNELS=="${sysfsBus prime.nvidiaBusId}", SYMLINK+="dri/nvidia-dgpu"
  '' + lib.optionalString (igpuBusId != "") ''
    SUBSYSTEM=="drm", KERNEL=="card[0-9]*", KERNELS=="${sysfsBus igpuBusId}", SYMLINK+="dri/igpu"
  '';

  home-manager.sharedModules = [{
    wayland.windowManager.hyprland.settings.env = [
      ("AQ_DRM_DEVICES,/dev/dri/nvidia-dgpu" + lib.optionalString (igpuBusId != "") ":/dev/dri/igpu")
    ];
  }];
}
