{ inputs, pkgs, ... }: {
  # Playing on the desktop from anywhere (brain: projects/dotfiles/remote-gaming-plan.md):
  # wake it with Wake-on-LAN through tphome (`ssh tphome wol desktop`), reach it
  # over Tailscale, stream with Sunshine (sunshine.nix) to Moonlight.

  # Tailscale: the Mac reaches Sunshine at `desktop` (MagicDNS) without opening
  # router ports. First time, on the desktop: `sudo tailscale up`.
  services.tailscale = {
    enable = true;
    # From unstable: 25.11 ships 1.90.9, which the admin console flags as
    # out of date (unstable has 1.106.x).
    package = inputs.nixpkgs-unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system}.tailscale;
    # UDP 41641, so peers can connect directly instead of through a DERP relay.
    openFirewall = true;
  };

  # Wake-on-LAN on the onboard RTL8125 (also needs ErP off and Wake on LAN / PME
  # on in the BIOS). MAC 74:56:3c:2b:f6:5a, used by `wol` on tphome.
  networking.interfaces.enp4s0.wakeOnLan.enable = true;
}
