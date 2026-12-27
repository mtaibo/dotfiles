# `status`: live full-screen system monitor (temperatures, load, memory, disks,
# network and processes) that stays open until q or Ctrl+C. Shared by every host.
{ pkgs, ... }: {
  home.packages = [
    (import ../lib { inherit pkgs; } "status" { libraries = [ pkgs.python3Packages.psutil ]; })
  ];
}
