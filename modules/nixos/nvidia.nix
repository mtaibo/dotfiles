{ config, lib, pkgs, ... }:
let
  wrapPrime = import ./lib/prime-offload.nix;
in {
  # With PRIME offload everything runs on the iGPU unless asked otherwise,
  # Minecraft included. Wrap Prism Launcher so it always runs on NVIDIA.
  environment.systemPackages = lib.mkIf config.hardware.nvidia.prime.offload.enable [
    (lib.hiPrio (wrapPrime {
      inherit pkgs;
      pkg = pkgs.prismlauncher;
      bin = "prismlauncher";
    }))
  ];

  services.xserver.videoDrivers = [ "nvidia" ];

  hardware.nvidia = {
    modesetting.enable = true;
    open = true;
    nvidiaSettings = true;
    package = config.boot.kernelPackages.nvidiaPackages.stable;
  };
}
