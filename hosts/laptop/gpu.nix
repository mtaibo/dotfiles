# Written by instalar-laptop: the NVIDIA card.
{ ... }: {
  imports = [ ../../modules/nixos/nvidia.nix ];
  hardware.nvidia.prime = {
    offload.enable = true;
    offload.enableOffloadCmd = true;
    nvidiaBusId = "PCI:1:0:0";
    intelBusId = "PCI:0:2:0";
  };
}
