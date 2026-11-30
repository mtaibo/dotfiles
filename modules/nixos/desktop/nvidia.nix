{ config, lib, pkgs, ... }: {
  # With PRIME offload everything runs on the Intel GPU unless asked
  # otherwise, Minecraft included, and it crawled there. Prism Launcher (and
  # so the game it starts) now always runs on the NVIDIA card.
  # (An overlay can't depend on the PRIME setting without infinite recursion,
  # so the wrapped launcher takes the place of the plain one in the PATH.)
  environment.systemPackages = lib.mkIf config.hardware.nvidia.prime.offload.enable [
    (lib.hiPrio (pkgs.symlinkJoin {
      name = "prismlauncher-nvidia-${pkgs.prismlauncher.version}";
      paths = [ pkgs.prismlauncher ];
      nativeBuildInputs = [ pkgs.makeWrapper ];
      postBuild = ''
        wrapProgram $out/bin/prismlauncher \
          --set __NV_PRIME_RENDER_OFFLOAD 1 \
          --set __NV_PRIME_RENDER_OFFLOAD_PROVIDER NVIDIA-G0 \
          --set __GLX_VENDOR_LIBRARY_NAME nvidia \
          --set __VK_LAYER_NV_optimus NVIDIA_only
      '';
    }))
  ];

  hardware.graphics = {
    enable = true;
    enable32Bit = true;
  };

  services.xserver.videoDrivers = [ "nvidia" ];

  hardware.nvidia = {
    modesetting.enable = true;
    open = true;
    nvidiaSettings = true;
    package = config.boot.kernelPackages.nvidiaPackages.stable;
  };
}
