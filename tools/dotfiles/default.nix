# `dotfiles` CLI (update, version, log) in TPCloud's terminal style, with
# version and git revision baked in from the flake at build time.
{ pkgs, dotfilesMeta, ... }@args:
let
  inherit (pkgs.stdenv.hostPlatform) isDarwin system;
  hasOs = args ? osConfig;
  hostKind = if isDarwin then "darwin" else if hasOs then "nixos" else "tphome";
  hostName = if hasOs then args.osConfig.networking.hostName else "tphome";
  repoPath = if isDarwin then "~/Dotfiles" else "~/dotfiles";
  flakeAttr = if isDarwin then hostName else if hostKind == "tphome" then "tphome" else "";

  dotfilesCli = import ../lib { inherit pkgs; } "dotfiles" {
    vars = {
      inherit (dotfilesMeta) version rev;
      inherit hostKind hostName system repoPath flakeAttr;
    };
  };
in {
  home.packages = [ dotfilesCli ];
}
