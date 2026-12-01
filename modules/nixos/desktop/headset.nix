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

  # Every time the receiver is plugged in (and at boot).
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="sound", KERNEL=="controlC*", ATTRS{idVendor}=="0951", ATTRS{idProduct}=="16da", RUN+="${pkgs.alsa-utils}/bin/amixer -c %n cset name='PCM Playback Volume' 100%%"
  '';
}
