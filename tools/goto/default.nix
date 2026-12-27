# `goto desktop|mac|pi`: opens an SSH terminal on another computer, finding its
# address and the key by itself. Alone it's a menu, and `goto claves` checks this
# computer's key and authorises it in assets/ssh/authorized_keys.
{ pkgs, ... }: {
  home.packages = [ (import ../lib { inherit pkgs; } "goto" { }) ];
}
