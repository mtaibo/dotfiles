# `dot-bridge`: what TP-Dot (TPCloud's module for his computers) may ask of this one. The Pi's key
# for it can only run `dot-bridge serve`, and changing anything needs his passkey, checked here:
# `dot-bridge trust <code>` once, by hand. Its key goes in assets/ssh/tp_dot_keys.
{ pkgs, ... }:
let
  inherit (pkgs.stdenv.hostPlatform) isDarwin;
  bin = "/etc/profiles/per-user/migueltaibo/bin";
  poweroff = [ "/run/current-system/sw/bin/systemctl" "poweroff" ];
  address = "tphome.taile81b99.ts.net"; # the Pi over Tailscale: the passkey works nowhere else
in {
  home.packages = [
    (import ../lib { inherit pkgs; } "dot-bridge" { libraries = [ pkgs.python3Packages.cryptography ]; })
  ];

  xdg.configFile."tp-dot/bridge.json".text = builtins.toJSON {
    name = if isDarwin then "MacBook" else "Desktop";
    user = "migueltaibo";
    rp_id = address;
    origins = [ "https://${address}" ];
    info = if isDarwin then [ "${bin}/mac" "info" ] else [ "/run/current-system/sw/bin/desktop-control" "info" ];
    sessions = [ "${bin}/crc-remote" "list" ];
    actions = {
      catch = [ "${bin}/crc-remote" "catch" ];
      close = [ "${bin}/crc-remote" "close" "{session}" ];
      # The Mac can't be turned back on from afar.
    } // (if isDarwin then { } else { off = poweroff; off-anyway = poweroff; });
  };
}
