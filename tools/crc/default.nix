# `crc`: menu of the Claude sessions that keep running with the terminal closed,
# on this computer and, over SSH, on the others. Each one is a normal Claude in
# tmux with Remote Control: enter opens it here, /exit closes it, and what's left
# with /bg (or ctrl-q) stays in tmux; on the Mac it also turns on the lid-closed
# mode (`mac`, modules/darwin/lid-closed.nix).
#
# `crc watch` runs on its own everywhere: it picks up what's left with /bg in any
# Claude once it's done working, and on the Mac keeps the lid mode on while some
# session works and turns it off when they've all been idle for a while.
{ pkgs, lib, ... }:
let
  inherit (pkgs.stdenv.hostPlatform) isDarwin isLinux;
  crc = import ../lib { inherit pkgs; } "crc" { };
in {
  home.packages = [
    crc
    # What the other computers call. Its own name, because older versions of `crc`
    # take any word they don't know as options for a new session.
    (pkgs.writeShellScriptBin "crc-remote" ''exec ${crc}/bin/crc remote "$@"'')
  ];

  systemd.user.services.crc-watch = lib.mkIf isLinux {
    Unit.Description = "Picks up the Claude sessions left with /bg";
    Service = {
      ExecStart = "${crc}/bin/crc watch";
      Restart = "always";
      RestartSec = 10;
    };
    Install.WantedBy = [ "default.target" ];
  };

  launchd.agents.crc-watch = lib.mkIf isDarwin {
    enable = true;
    config = {
      ProgramArguments = [ "${crc}/bin/crc" "watch" ];
      RunAtLoad = true;
      KeepAlive = true;
      ThrottleInterval = 10;
      StandardOutPath = "/tmp/crc-watch.log";
      StandardErrorPath = "/tmp/crc-watch.log";
    };
  };
}
