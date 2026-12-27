# `goto desktop|mac|pi`: opens an SSH terminal on another computer, finding its
# address and the key by itself. Alone it's a menu, and `goto claves` manages
# the keys that can enter (assets/ssh): lists, adds, removes and renews them.
{ pkgs, ... }: {
  home.packages = [ (import ../lib { inherit pkgs; } "goto" { }) ];
}
