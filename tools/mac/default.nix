# `mac`: keeps the MacBook working with the lid closed (`mac on [2h]` / `off` /
# `status` / `claude` / `keychain`, or its menu), from the Mac itself, the desktop and the Pi.
# The Mac's half is modules/darwin/lid-closed.nix.
{ pkgs, ... }: {
  home.packages = [ (import ../lib { inherit pkgs; } "mac" { }) ];
}
