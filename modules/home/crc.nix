# `crc`: menu of the Claude sessions that keep running with the terminal closed.
# Picks up the ones left with /bg and moves them to tmux with Remote Control; on
# the Mac it also turns on the lid-closed mode (`mac`, modules/darwin/lid-closed.nix).
{ pkgs, ... }: {
  home.packages = [ (import ../common/cli.nix { inherit pkgs; } "crc") ];
}
