# ScreenOff: ⌃⌥⌘B turns the screen off and ignores every key and touch until
# Touch ID. Home Manager module (imported from hosts/macbook/home.nix).
{ config, lib, ... }:
let
  app = import ./swift-app.nix { inherit lib config; } {
    name = "ScreenOff";
    src = ../../assets/macos/screen-off/main.swift;
    agent = "screen-off";
  };
in {
  home.activation.buildScreenOff = app.activation;

  launchd.agents.screen-off = {
    enable = true;
    config = {
      ProgramArguments = [ app.path ];
      RunAtLoad = true;
      KeepAlive = true;
      ProcessType = "Interactive";
    };
  };
}
