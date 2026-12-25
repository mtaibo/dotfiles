{ config, pkgs, lib, ... }:
let
  inherit (pkgs.stdenv.hostPlatform) isDarwin isLinux;
in {
  home.packages = [
    pkgs.tmux
    # `pull`: git pull every GitHub repo in ~/workspace plus the dotfiles.
    (pkgs.writeShellScriptBin "pull" (builtins.readFile ./pull.sh))
    (pkgs.writeShellScriptBin "crc" ''
      set -euo pipefail

      # Lid-closed mode (macOS only): keeps the Mac awake with the lid shut so
      # the phone can drive it over the cable (sudoers rule in hosts/macbook/default.nix).
      mac=false
      [ "$(uname)" = Darwin ] && mac=true
      lid() { $mac && sudo -n /usr/bin/pmset disablesleep "$1" 2>/dev/null || true; }

      if [ "''${1:-}" = "--close" ]; then
        sessions=$(tmux list-sessions -F '#{session_name}' 2>/dev/null | grep '^crc-' || true)
        if [ -n "$sessions" ]; then
          echo "$sessions" | while IFS= read -r session; do
            tmux kill-session -t "$session"
            echo "crc: closed $session"
          done
        else
          echo "crc: no background sessions running"
        fi
        lid 0
        $mac && echo "crc: lid sleep back to normal"
        exit 0
      fi

      if $mac; then
        if command -v batt >/dev/null; then
          batt limit 80 >/dev/null 2>&1 && echo "crc: battery limited to 80%" \
            || echo "crc: batt couldn't set the 80% limit (is its daemon installed?)"
        else
          echo "crc: batt isn't installed, battery limit not applied"
        fi
        if sudo -n /usr/bin/pmset disablesleep 1 2>/dev/null; then
          echo "crc: lid can be closed, the Mac stays awake"
        else
          echo "crc: couldn't disable lid sleep (run 'update' to install the sudoers rule)"
        fi
      fi

      session="crc-$(date +%s)-$$"
      tmux new-session -d -s "$session" -- sh -c '
        claude remote-control "$@"
        n=$(tmux list-sessions -F "#{session_name}" 2>/dev/null | grep -c "^crc-" || true)
        if [ "$n" -le 1 ] && [ "$(uname)" = Darwin ]; then
          sudo -n /usr/bin/pmset disablesleep 0 2>/dev/null || true
        fi
      ' sh "$@" \; set-option -t "$session" remain-on-exit on

      yn='\[[yY]/[nN]\]|\([yY]/[nN]\)'
      enter='1\. *(Yes|Sí)|Trust .*\?|Do you trust|Press Enter to continue'
      answered=""
      for _ in $(seq 30); do
        sleep 1
        [ "$(tmux display-message -p -t "$session" '#{pane_dead}' 2>/dev/null)" = 1 ] && break
        screen=$(tmux capture-pane -p -J -t "$session" 2>/dev/null || true)
        grep -qE 'Connected|space to show QR' <<<"$screen" && break
        prompt=$(grep -E "$yn|$enter" <<<"$screen" | tail -n 1 \
          | sed -E 's/([]\)]) *[yYnN]? *$/\1/' || true)
        [ -z "$prompt" ] && continue
        grep -qxF -- "$prompt" <<<"$answered" && continue
        answered="$answered"$'\n'"$prompt"
        if grep -qE "$yn" <<<"$prompt"; then
          tmux send-keys -t "$session" y Enter
        else
          tmux send-keys -t "$session" Enter
        fi
      done

      if [ "$(tmux display-message -p -t "$session" '#{pane_dead}' 2>/dev/null || echo 1)" = 1 ]; then
        tmux capture-pane -p -J -S - -t "$session" 2>/dev/null | grep -v -e '^$' -e '^Pane is dead' || true
        tmux kill-session -t "$session" 2>/dev/null || true
        lid 0
        echo "crc: claude remote-control exited, nothing left running"
        exit 1
      fi
      tmux set-option -t "$session" remain-on-exit off
      echo "crc: running in background (tmux session: $session)"
      echo "crc: attach with: tmux attach -t $session"
      echo "crc: close all with: crc --close"
    '')
  ];

  home.file.".hushlogin".text = "";

  programs.zsh = {
    enable = true;
    enableCompletion = true;
    autosuggestion.enable = true;
    syntaxHighlighting.enable = true;

    shellAliases = {
      l = "eza -lhH --icons --group-directories-first --git";
      ls = "eza --icons --group-directories-first";
      ll = "eza -lghHa --icons --group-directories-first";
      la = "eza -a --icons --group-directories-first";
      lt = "eza --tree --level=4 --ignore-glob='.git|node_modules|target|venv|.venv' --icons";
      cat = "bat";
      gl = "git log --oneline --graph --all";

      update = if isDarwin
        then "sudo darwin-rebuild switch --flake ~/Dotfiles#macbook"
        # On a specialisation boot (NixOS EAC), stay on it.
        else "sudo nixos-rebuild switch --flake ~/dotfiles $([ -r /etc/specialisation ] && echo --specialisation $(cat /etc/specialisation))";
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

      fastfetch() {
        local lang=()
        if [ "$(cat "''${XDG_RUNTIME_DIR:-/nonexistent}/system-language" 2>/dev/null)" = en ]; then
          lang=(--config ~/.config/fastfetch/config-en.jsonc)
        fi
        if [ "$TERM" = xterm-kitty ] && [ -z "$TMUX" ] && [ -z "$SSH_CONNECTION" ]; then
          command fastfetch "''${lang[@]}" --pipe false "$@"
        ${lib.optionalString isLinux ''
        elif [ "$TERM" = xterm-kitty ] && [ -z "$TMUX" ]; then
          command fastfetch "''${lang[@]}" --pipe false --logo-type kitty "$@"
        ''}else
          command fastfetch "''${lang[@]}" --pipe false --logo-type builtin --logo ${if isDarwin
            then "macos_small"
            else ''"$([ -e /etc/NIXOS ] && echo NixOS_small || echo raspbian_small)"''} "$@"
        fi
      }
      fastfetch

      if command -v opam &>/dev/null && [ -f "$HOME/.opam/config" ]; then
        eval "$(opam env)"
      fi
    '';
  };
}
