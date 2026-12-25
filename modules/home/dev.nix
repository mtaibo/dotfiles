# Development & university toolchains (imported by macbook and migueltaibo on
# NixOS; omitted on pablotaibo and headless tphome).
{ pkgs, lib, ... }:
let
  inherit (pkgs.stdenv.hostPlatform) isDarwin isLinux;
  simulaDir = if isDarwin then "$HOME/Workspace/udc-ec" else "$HOME/workspace/udc-ec";

  simula = pkgs.writeShellScriptBin "simula" ''
    set -euo pipefail

    if [ "''${1:-}" = "--close" ]; then
      sessions=$(tmux list-sessions -F '#{session_name}' 2>/dev/null | grep '^simula-' || true)
      if [ -z "$sessions" ]; then
        echo "simula: no sessions running"
        exit 0
      fi
      echo "$sessions" | while IFS= read -r session; do
        tmux kill-session -t "$session"
        echo "simula: closed $session"
      done
      exit 0
    fi

    session="simula-$(date +%s)-$$"
    tmux new-session -d -s "$session" -c "${simulaDir}" -- ${pkgs.jdk21}/bin/java -jar "${simulaDir}/Simula3MSv4_13.jar"
    sleep 2
    if ! tmux has-session -t "$session" 2>/dev/null; then
      echo "simula: Simula3MS exited right away (try: java -jar ${simulaDir}/Simula3MSv4_13.jar)"
      exit 1
    fi
    echo "simula: opened (tmux session: $session)"
    echo "simula: close all with: simula --close"
  '';
in {
  home.packages = with pkgs; [
    nodejs_22
    ocaml
    opam
    jdk21
    maven
    platformio-core
    rustup
    simula
  ] ++ lib.optionals isLinux [
    # C toolchain outside Neovim (macOS uses Xcode's).
    gcc
    gnumake
  ];
}
