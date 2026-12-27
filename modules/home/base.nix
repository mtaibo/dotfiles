# Core Home Manager layer shared by EVERY machine (desktop, laptop, macbook, tphome):
# shell, prompt, fastfetch, Neovim, AI CLIs, git/gh and base CLI utilities.
{ pkgs, pkgsUnstable, lib, ... }: {
  imports = [
    ../../tools/dotfiles
    ../../tools/status
    ../../tools/crc
    ../../tools/pull
    ../../tools/help
    ../../tools/goto
    ./shell.nix
    ./ssh.nix
    ./starship.nix
    ./fastfetch.nix
    ./antigravity.nix
    ./editors/nvim.nix
  ];

  home.username = lib.mkDefault "migueltaibo";
  home.homeDirectory = lib.mkDefault "/home/migueltaibo";
  home.stateVersion = "25.11";

  # Shared across all accounts (including pablotaibo, so Miguel can commit/fix
  # repos from Pablo's account too).
  programs.git = {
    enable = true;
    settings = {
      user.name = "Miguel Taibo";
      user.email = "dev@migueltaibo.com";
      init.defaultBranch = "main";
    };
  };

  programs.gh.enable = true;
  xdg.configFile."gh/config.yml".force = true;

  home.file.".config/opencode/opencode.json" = {
    source = ../../assets/opencode/opencode.json;
    force = true;
  };

  home.packages = with pkgs; [
    eza
    bat
    unzip
    zip
    opencode
    pkgsUnstable.claude-code
    pkgsUnstable.antigravity-cli
  ] ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
    valgrind
  ];

  programs.home-manager.enable = true;
  manual.html.enable = false;
  manual.json.enable = false;
  manual.manpages.enable = false;
}
