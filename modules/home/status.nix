# `status`: live full-screen system monitor (temperatures, load, memory, disks,
# network and processes) that stays open until q or Ctrl+C. Shared by every host.
{ pkgs, ... }: {
  home.packages = [
    (pkgs.writers.writePython3Bin "status" {
      libraries = [ pkgs.python3Packages.psutil ];
      flakeIgnore = [ "E501" "E203" ];
    } (builtins.readFile ../../assets/status/status.py))
  ];
}
