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

  scriptSrc = builtins.replaceStrings
    [ "@version@" "@rev@" "@hostKind@" "@hostName@" "@system@" "@repoPath@" "@flakeAttr@" ]
    [ dotfilesMeta.version dotfilesMeta.rev hostKind hostName system repoPath flakeAttr ]
    (builtins.readFile ../../assets/dotfiles-cli/dotfiles.py);

  dotfilesCli = pkgs.writers.writePython3Bin "dotfiles" {
    flakeIgnore = [ "E501" "E203" ];
  } scriptSrc;
in {
  home.packages = [ dotfilesCli ];
}
