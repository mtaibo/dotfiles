{ config, pkgs, lib, ... }:
let
  inherit (pkgs.stdenv.hostPlatform) isDarwin isLinux;
in {
  home.packages = [ pkgs.tmux ];

  home.file.".hushlogin".text = "";

  programs.zsh = {
    enable = true;
    enableCompletion = true;
    autosuggestion.enable = true;
    syntaxHighlighting.enable = true;

    shellAliases = {
      ls = "eza --icons --group-directories-first";
      ll = "eza -lghHa --icons --group-directories-first";
      la = "eza -a --icons --group-directories-first";
      lt = "eza --tree --level=4 --ignore-glob='.git|node_modules|target|venv|.venv' --icons";
      cat = "bat";
      gl = "git log --oneline --graph --all";

      update = "dotfiles update";
      version = "dotfiles version";
    } // lib.optionalAttrs isDarwin {
      icloud = "cd ~/Library/Mobile\\ Documents/com\\~apple\\~CloudDocs";
    } // lib.optionalAttrs isLinux {
      open = "setsid xdg-open";
    };

    initContent = let
      lsColors = "di=1;34:ln=36:or=31:ex=1;35:pi=35:so=35:bd=35:cd=35";
      ezaColors = lib.concatStringsSep ":" [
        "reset"
        lsColors
        "fi=0:mp=1;34:sp=35:lp=36:cc=36"
        "ur=34:uw=35:ux=36:ue=36:gr=34:gw=35:gx=36:tr=34:tw=35:tx=36"
        "su=35:sf=35:xa=90:oc=34"
        "sn=37:sb=90:df=37:ds=90"
        "uu=34:uR=35:un=90:gu=34:gR=35:gn=90"
        "lc=90:lm=36:da=90:xx=90:hd=4;90"
        "ga=36:gm=34:gd=31:gv=35:gt=35:gi=90:gc=31"
        "Gm=34:Go=35:Gc=36:Gd=35"
        "im=35:vi=35:mu=35:lo=35:cr=36:do=37:co=35:tm=90:cm=90:bu=1;36:sc=0"
      ];
    in ''
      export LS_COLORS='${lsColors}'
      typeset -U path
      path+=(/usr/local/bin)
      export EZA_COLORS='${ezaColors}'

      ${lib.optionalString isDarwin ''
      # Add Xcode SDK man pages (e.g. system call manuals).
      if command -v xcrun &>/dev/null; then
        export MANPATH="$(xcrun --show-sdk-path)/usr/share/man:''${MANPATH:-}"
      fi
      ''}

      # Long listing where a symlink ends in its arrow, without the target; `ll`
      # shows the full path. eza has no option for it, so sed cuts it.
      # NixOS's own `l` alias goes first: zsh would expand it in the definition.
      unalias l 2>/dev/null
      l() {
        setopt localoptions pipefail
        local -a opts=(-lhH --icons --group-directories-first --git)
        if [[ ! -t 1 ]]; then
          command eza $opts "$@"
          return
        fi
        command eza $opts --icons=always --color=always "$@" |
          command sed -E $'s/ (\e\\[[0-9;]*m->\e\\[0m) .*$/ \\1/'
      }

      # Picks the layout by terminal size: everything beside the logo, or the
      # compact one with the logo on top (narrow) or on the left (short).
      fastfetch() {
        local name=config
        local -a opts
        if (( COLUMNS < 86 )); then
          name=compact
        elif (( LINES < 22 )); then
          name=compact
          opts=(--logo-position left --logo-padding-left 2 --logo-padding-right 4)
        fi
        if [ "$(cat "''${XDG_RUNTIME_DIR:-/nonexistent}/system-language" 2>/dev/null)" = en ]; then
          name=$name-en
        fi
        command fastfetch --config ~/.config/fastfetch/$name.jsonc --pipe false $opts "$@"
      }
      fastfetch

      if command -v opam &>/dev/null && [ -f "$HOME/.opam/config" ]; then
        eval "$(opam env)"
      fi
    '';
  };
}
