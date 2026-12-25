# Wraps a binary with NVIDIA PRIME render offload env vars so games and
# launchers use the discrete GPU on hybrid laptops instead of the iGPU.
{ pkgs, pkg, bin }:
pkgs.symlinkJoin {
  name = "${bin}-nvidia-${pkg.version or "wrapped"}";
  paths = [ pkg ];
  nativeBuildInputs = [ pkgs.makeWrapper ];
  postBuild = ''
    wrapProgram "$out/bin/${bin}" \
      --set __NV_PRIME_RENDER_OFFLOAD 1 \
      --set __NV_PRIME_RENDER_OFFLOAD_PROVIDER NVIDIA-G0 \
      --set __GLX_VENDOR_LIBRARY_NAME nvidia \
      --set __VK_LAYER_NV_optimus NVIDIA_only
  '';
}
