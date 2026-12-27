# `crc`: menu of the Claude sessions that keep running with the terminal closed,
# on this computer and, over SSH, on the others. Picks up the ones left with /bg
# and moves them to tmux with Remote Control; on the Mac it also turns on the
# lid-closed mode (`mac`, modules/darwin/lid-closed.nix).
{ pkgs, ... }:
let
  crc = import ../common/cli.nix { inherit pkgs; } "crc";
in {
  home.packages = [
    crc
    # What the other computers call. Its own name, because older versions of `crc`
    # take any word they don't know as options for a new session.
    (pkgs.writeShellScriptBin "crc-remote" ''exec ${crc}/bin/crc remote "$@"'')
  ];
}
