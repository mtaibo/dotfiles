# NoiseToggle: the F5 (dictation) key switches the AirPods between Noise
# Cancellation and Transparency. Home Manager module (imported from
# hosts/macbook/home.nix).
{ config, lib, ... }:
let
  app = import ./swift-app.nix { inherit lib config; } {
    name = "NoiseToggle";
    src = ../../assets/macos/noise-toggle/main.swift;
    agent = "noise-toggle";
  };
in {
  home.activation.buildNoiseToggle = app.activation;

  launchd.agents.noise-toggle = {
    enable = true;
    config = {
      ProgramArguments = [ app.path ];
      RunAtLoad = true;
      KeepAlive = true;
      ProcessType = "Interactive";
    };
  };
}
