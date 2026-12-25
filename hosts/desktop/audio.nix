# Desktop audio hardware: HyperX Cloud Stinger Wireless USB headset and the
# Gigabyte B760M ALC897 analog speaker output.
{ pkgs, ... }: {
  # Keep the analog speaker awake with 2 bits of inaudible dither noise and
  # disable suspend so quiet scenes don't clip the first words after standby.
  services.pipewire.wireplumber.extraConfig."50-speaker-keep-awake" = {
    "monitor.alsa.rules" = [{
      matches = [{ "node.name" = "~alsa_output.pci-0000_00_1f.3.analog*"; }];
      actions.update-props = {
        "dither.noise" = 2;
        "session.suspend-timeout-seconds" = 0;
      };
    }];
  };

  # HyperX Cloud Stinger Wireless (USB 0951:16da): its hardware mixer loses
  # L/R balance below 100 %, so use PipeWire soft-mixer and pin hardware gain.
  services.pipewire.wireplumber.extraConfig."51-hyperx-stinger" = {
    "monitor.alsa.rules" = [{
      matches = [{ "device.name" = "~alsa_card.usb-Kingston_HyperX_Cloud_Stinger_Wireless*"; }];
      actions.update-props."api.alsa.soft-mixer" = true;
    }];
  };

  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="sound", KERNEL=="controlC*", ATTRS{idVendor}=="0951", ATTRS{idProduct}=="16da", RUN+="${pkgs.alsa-utils}/bin/amixer -c %n cset name='PCM Playback Volume' 100%%", RUN+="${pkgs.alsa-utils}/bin/amixer -c %n cset name='Mic Capture Volume' 100%%"
  '';

  services.pipewire.wireplumber.extraConfig."52-hyperx-stinger-mic" = {
    "monitor.alsa.rules" = [{
      matches = [{ "node.name" = "~alsa_input.usb-Kingston_HyperX_Cloud_Stinger_Wireless*"; }];
      actions.update-props = { "priority.session" = 2500; "priority.driver" = 2500; };
    }];
  };

  services.pipewire.extraConfig.pipewire."60-hyperx-mic-filter" = import ../../modules/nixos/lib/mic-filter.nix {
    inherit pkgs;
    name = "hyperx_mic_filter";
    description = "HyperX Mic (filtered)";
    target = "alsa_input.usb-Kingston_HyperX_Cloud_Stinger_Wireless-00.mono-fallback";
  };
}
