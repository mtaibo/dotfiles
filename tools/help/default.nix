# `help [command]`: lists the commands in tools/ and explains each one. A new tool
# needs its entry in help.py.
{ pkgs, ... }: {
  home.packages = [ (import ../lib { inherit pkgs; } "help" { }) ];
}
