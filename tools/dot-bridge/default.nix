# `dot-bridge`: what TPDot (TPCloud's module for his computers) may ask of this one. The Pi's key
# for it can only run `dot-bridge serve`, and changing anything needs his passkey, checked here:
# `dot-bridge trust <code>` once, by hand. Its key goes in assets/ssh/tpdot_keys.
{ pkgs, ... }:
let
  inherit (pkgs.stdenv.hostPlatform) isDarwin isAarch64;
  onPi = !isDarwin && isAarch64;
  bin = if onPi then "/home/migueltaibo/.nix-profile/bin" else "/etc/profiles/per-user/migueltaibo/bin";
  poweroff = [ "/run/current-system/sw/bin/systemctl" "poweroff" ];
  address = "cloud.migueltaibo.com"; # TPCloud's: the passkey is the one he signs in with
in {
  home.packages = [
    (import ../lib { inherit pkgs; } "dot-bridge" { libraries = [ pkgs.python3Packages.cryptography ]; })
  ];

  xdg.configFile."tpdot/bridge.json".text = builtins.toJSON {
    name = if isDarwin then "MacBook" else if onPi then "Raspberry" else "Desktop";
    user = "migueltaibo";
    rp_id = address;
    # Only TPDot's own origin (TPCloud's names at port 8444, see TPCloud's `origin_port`): a page on
    # TPCloud's origin could otherwise ask for the same passkey's signature in TPDot's place.
    origins = map (name: "https://${name}:8444") [ address "cloud.local" "tpcloud.local" "tphome.taile81b99.ts.net" ];
    info = if isDarwin then [ "${bin}/mac" "info" ] else if onPi then [ ] else [ "/run/current-system/sw/bin/desktop-control" "info" ];
    sessions = [ "${bin}/crc-remote" "list" ];
    folders = [ "${bin}/crc-remote" "folders" ];
    actions = {
      catch = [ "${bin}/crc-remote" "catch" ];
      close = [ "${bin}/crc-remote" "close" "{session}" ];
      open = [ "${bin}/crc-remote" "new" "{session}" ];
      # The Mac and the Pi can't be turned back on from afar.
    } // (if isDarwin || onPi then { } else { off = poweroff; off-anyway = poweroff; });
  };
}
