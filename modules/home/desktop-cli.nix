# `desktop`: menu to turn the NixOS desktop on and off (also `desktop on
# [miguel|pablo]` / `off` / `status`, the desktop's live monitor), for the Mac and
# the Pi. It wakes through the Pi's `wol`; the other half is `desktop-control` in
# hosts/desktop/remote-play.nix.
{ pkgs, ... }: {
  home.packages = [
    (pkgs.writers.writePython3Bin "desktop" {
      flakeIgnore = [ "E501" "E203" ];
    } (builtins.replaceStrings
      [ "@onPi@" ]
      [ (if pkgs.stdenv.hostPlatform.isDarwin then "0" else "1") ]
      (builtins.readFile ../../assets/desktop/desktop.py)))
  ];
}
