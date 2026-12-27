# Builds one of the menu commands in assets/ with the shared assets/cli/tui.py.
{ pkgs }: name:
let
  tui = pkgs.python3Packages.toPythonModule (pkgs.runCommand "tui" { } ''
    install -Dm644 ${../../assets/cli/tui.py} $out/${pkgs.python3.sitePackages}/tui.py
  '');
in pkgs.writers.writePython3Bin name {
  libraries = [ tui ];
  flakeIgnore = [ "E501" "E203" ];
} (builtins.replaceStrings
  [ "@onPi@" ]
  [ (if pkgs.stdenv.hostPlatform.isLinux && pkgs.stdenv.hostPlatform.isAarch64 then "1" else "0") ]
  (builtins.readFile (../../assets + "/${name}/${name}.py")))
