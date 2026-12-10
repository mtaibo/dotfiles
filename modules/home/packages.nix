{ pkgs, lib, pkgsUnstable, ... }:
let
  # There's no system Wine: winetricks runs on Proton's Wine, inside steam-run
  # (programs.steam's FHS env), which has the 32-bit loader and libraries its
  # 32-bit processes need (nix-ld only covers 64-bit). $PROTONPATH picks
  # another Proton; a set $WINE is left alone.
  winetricks = pkgs.writeShellScriptBin "winetricks" ''
    real=${pkgs.winetricks}/bin/winetricks
    if [ -z "''${WINE:-}" ]; then
      for proton in \
        "''${PROTONPATH:-}" \
        "$HOME/games/steam/SteamLibrary/steamapps/common/Proton - Experimental" \
        "$HOME/.local/share/Steam/steamapps/common/Proton - Experimental"; do
        if [ -n "$proton" ] && [ -x "$proton/files/bin/wine" ]; then
          export WINE="$proton/files/bin/wine"
          export WINESERVER="$proton/files/bin/wineserver"
          if command -v steam-run >/dev/null 2>&1; then
            exec steam-run "$real" "$@"
          fi
          break
        fi
      done
    fi
    exec "$real" "$@"
  '';
in {
  home.packages = with pkgs; [
    eza
    bat
    unzip
    zip
    pkgs.opencode
    pkgsUnstable.claude-code
    pkgsUnstable.antigravity-cli
    nodejs_22
    ocaml
    opam
    jdk21
    maven
    platformio-core
    rustup
  ] ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin [
    kitty
  ] ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
    # C from any terminal, not only inside Neovim (the Mac has Xcode's).
    gcc
    gnumake
    # Memory leak checks (Linux only: it doesn't run on Apple Silicon).
    valgrind
    bibata-cursors
    grim
    slurp
    # Run Windows games outside Steam with Proton (umu-run) and patch
    # Wine prefixes with the runtimes they need (winetricks).
    umu-launcher
    winetricks
  ];
}