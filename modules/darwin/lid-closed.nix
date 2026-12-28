# Working with the lid closed: the guard that ends the mode on too much heat, low
# battery or the time limit, and SSH over Tailscale to control it (`mac`,
# tools/mac).
{ lib, pkgs, ... }:
let
  mac = "${import ../../tools/lib { inherit pkgs; } "mac" { }}/bin/mac";
  piAddress = "100.117.91.125"; # tphome over Tailscale
  keysIn = file: lib.filter (k: k != "") (lib.splitString "\n" (builtins.readFile file));
  # The Pi's keys that may only control this computer. `goto claves` renews them.
  controlKeys = keysIn ../../assets/ssh/control_keys;
  dotKeys = keysIn ../../assets/ssh/tp_dot_keys; # TP-Dot's, only for tools/dot-bridge
  dotBridge = "/etc/profiles/per-user/migueltaibo/bin/dot-bridge serve";
in {
  # `mac` toggles lid sleep without a password prompt.
  security.sudo.extraConfig = ''
    migueltaibo ALL=(root) NOPASSWD: /usr/bin/pmset disablesleep 0, /usr/bin/pmset disablesleep 1
  '';

  # As root: only root can read macOS's thermal pressure, and it has to work with
  # nobody logged in. `command` waits for the Nix volume at boot (see batt.nix).
  launchd.daemons.mac-guard = {
    command = "${mac} guard";
    serviceConfig = {
      RunAtLoad = true;
      KeepAlive = true;
      StandardOutPath = "/var/log/mac-guard.log";
      StandardErrorPath = "/var/log/mac-guard.log";
    };
  };

  # Keys only, and only from Tailscale's addresses.
  services.openssh = {
    enable = true;
    extraConfig = ''
      PasswordAuthentication no
      KbdInteractiveAuthentication no
      PermitRootLogin no
      AllowUsers migueltaibo@100.64.0.0/10 migueltaibo@fd7a:115c:a1e0::/48
      ClientAliveInterval 60
      ClientAliveCountMax 10
    '';
  };
  users.users.migueltaibo.openssh.authorizedKeys = {
    keyFiles = [ ../../assets/ssh/authorized_keys ];
    # The Pi may only watch it, list and close Claude's sessions and turn the mode on and off, never open a shell.
    keys = map (key: ''from="${piAddress}",restrict,pty,command="${mac} control" ${key}'') controlKeys
      ++ map (key: ''from="${piAddress}",restrict,command="${dotBridge}" ${key}'') dotKeys;
  };
}
