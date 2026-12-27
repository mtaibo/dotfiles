# ~/.ssh/config: `ssh desktop|mac|pi` (scp and rsync too) from any of Miguel's
# computers, over Tailscale. The keys themselves are managed by `goto claves`.
{ config, lib, pkgs, ... }:
let
  inherit (pkgs.stdenv.hostPlatform) isLinux isAarch64;
  # On the Pi, tphome may only control the others (assets/ssh/control_keys).
  key = if isLinux && isAarch64 then "goto" else "tphome";
  computer = hostname: {
    inherit hostname;
    user = "migueltaibo";
    identityFile = "~/.ssh/${key}";
    extraOptions.StrictHostKeyChecking = "accept-new";
  };
in lib.mkIf (config.home.username == "migueltaibo") {
  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;
    matchBlocks = {
      "desktop" = computer "100.72.243.69";
      "mac macbook" = computer "100.102.130.49";
      "pi tphome" = computer "100.117.91.125";
    };
  };
}
