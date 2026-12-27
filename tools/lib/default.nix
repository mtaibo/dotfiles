# Builds the Python command `name` from tools/<name>/<name>.py with the shared
# modules here: cli.py (colours, spinner), tui.py (full-screen menus),
# activity.py (who is using the computer and what for) and fastfetch.py (the
# Mac's sensors). Each
# `vars.x` replaces "@x@" in the script.
{ pkgs }: name: { vars ? { }, libraries ? [ ] }:
let
  inherit (pkgs) lib;
  inherit (pkgs.stdenv.hostPlatform) isLinux isAarch64;
  shared = pkgs.python3Packages.toPythonModule (pkgs.runCommand "dotfiles-tools-lib" { } ''
    install -Dm644 -t $out/${pkgs.python3.sitePackages} ${./activity.py} ${./cli.py} ${./fastfetch.py} ${./tui.py}
    cd $out/${pkgs.python3.sitePackages}
    for f in *.py; do mv "$f" "''${f#*-}"; done
  '');
  allVars = { onPi = if isLinux && isAarch64 then "1" else "0"; } // vars;
in pkgs.writers.writePython3Bin name {
  libraries = [ shared ] ++ libraries;
  flakeIgnore = [ "E501" "E203" ];
} (builtins.replaceStrings
  (map (n: "@${n}@") (lib.attrNames allVars))
  (lib.attrValues allVars)
  (builtins.readFile (./.. + "/${name}/${name}.py")))
