# `dot-bridge`: what TPDot (TPCloud's module for his computers) may ask of this one. The Pi's key
# for it can only run `dot-bridge serve`, and changing anything needs his passkey, checked here:
# `dot-bridge trust <code>` once, by hand. Its key goes in assets/ssh/tpdot_keys.
{ pkgs, ... }:
let
  inherit (pkgs.stdenv.hostPlatform) isDarwin;
  bin = "/etc/profiles/per-user/migueltaibo/bin";
  poweroff = [ "/run/current-system/sw/bin/systemctl" "poweroff" ];
  address = "cloud.migueltaibo.com"; # TPCloud's: the passkey is the one he signs in with
in {
  home.packages = [
    (import ../lib { inherit pkgs; } "dot-bridge" { libraries = [ pkgs.python3Packages.cryptography ]; })
  ];

  xdg.configFile."tpdot/bridge.json".text = builtins.toJSON {
    name = if isDarwin then "MacBook" else "Desktop";
    user = "migueltaibo";
    rp_id = address;
    origins = [ "https://${address}" "https://cloud.local" ];
    info = if isDarwin then [ "${bin}/mac" "info" ] else [ "/run/current-system/sw/bin/desktop-control" "info" ];
    sessions = [ "${bin}/crc-remote" "list" ];
    actions = {
      catch = [ "${bin}/crc-remote" "catch" ];
      close = [ "${bin}/crc-remote" "close" "{session}" ];
      # The Mac can't be turned back on from afar.
    } // (if isDarwin then { } else { off = poweroff; off-anyway = poweroff; });
  };
}
