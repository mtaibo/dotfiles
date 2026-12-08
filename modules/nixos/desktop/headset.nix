{ pkgs, ... }: {
  # HyperX Cloud Stinger Wireless (USB 0951:16da): its receiver plays the
  # right channel much quieter than the left whenever its own volume is below
  # the maximum, so PipeWire does the volume in software and the receiver's
  # mixer stays at 100 %.
  services.pipewire.wireplumber.extraConfig."51-hyperx-stinger" = {
    "monitor.alsa.rules" = [{
      matches = [{ "device.name" = "~alsa_card.usb-Kingston_HyperX_Cloud_Stinger_Wireless*"; }];
      actions.update-props."api.alsa.soft-mixer" = true;
    }];
  };

  # Every time the receiver is plugged in (and at boot). The mic comes in very
  # quiet at the receiver's default gain (64 of 70), so it goes to the top.
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="sound", KERNEL=="controlC*", ATTRS{idVendor}=="0951", ATTRS{idProduct}=="16da", RUN+="${pkgs.alsa-utils}/bin/amixer -c %n cset name='PCM Playback Volume' 100%%", RUN+="${pkgs.alsa-utils}/bin/amixer -c %n cset name='Mic Capture Volume' 100%%"
  '';

  # Its mic wins over the motherboard's whenever the receiver is plugged in.
  services.pipewire.wireplumber.extraConfig."52-hyperx-stinger-mic" = {
    "monitor.alsa.rules" = [{
      matches = [{ "node.name" = "~alsa_input.usb-Kingston_HyperX_Cloud_Stinger_Wireless*"; }];
      actions.update-props = { "priority.session" = 2500; "priority.driver" = 2500; };
    }];
  };

  # The shared mic chain (modules/nixos/mic-filter.nix): games and Discord
  # record from "HyperX Mic (filtered)".
  services.pipewire.extraConfig.pipewire."60-hyperx-mic-filter" = import ../mic-filter.nix {
    inherit pkgs;
    name = "hyperx_mic_filter";
    description = "HyperX Mic (filtered)";
    target = "alsa_input.usb-Kingston_HyperX_Cloud_Stinger_Wireless-00.mono-fallback";
  };
}
