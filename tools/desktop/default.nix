# `desktop`: menu to turn the NixOS desktop on and off and watch its live monitor
# (also `desktop on [miguel|pablo]` / `off` / `status` / `chrome`), for the Mac, the Pi and the
# desktop itself, where `desktop change` also switches it between local and remote
# mode. It wakes through the Pi's `wol`; the desktop's half is
# hosts/desktop/remote-play.nix.
{ pkgs, ... }@args:
let
  inherit (pkgs.stdenv.hostPlatform) isDarwin;
  onDesktop = !isDarwin && (args.osConfig.networking.hostName or "") == "desktop";
in {
  home.packages = [
    (import ../lib { inherit pkgs; } "desktop" {
      vars.where = if isDarwin then "mac" else if onDesktop then "desktop" else "pi";
    })
  ];
}
