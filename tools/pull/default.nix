# `pull`: git pull every GitHub repo in ~/workspace plus the dotfiles.
{ pkgs, ... }: {
  home.packages = [ (pkgs.writeShellScriptBin "pull" (builtins.readFile ./pull.sh)) ];
}
