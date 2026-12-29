# `crc`: menu of the Claude sessions that keep running with the terminal closed,
# on this computer and, over SSH, on the others. Each one is a normal Claude in
# tmux with Remote Control: enter opens it here, /exit closes it, and what's left
# with /bg goes back to tmux by itself; on the Mac it also turns on the lid-closed
# mode (`mac`, modules/darwin/lid-closed.nix).
{ pkgs, ... }:
let
  crc = import ../lib { inherit pkgs; } "crc" { };
in {
  home.packages = [
    crc
    # What the other computers call. Its own name, because older versions of `crc`
    # take any word they don't know as options for a new session.
    (pkgs.writeShellScriptBin "crc-remote" ''exec ${crc}/bin/crc remote "$@"'')
  ];
}
