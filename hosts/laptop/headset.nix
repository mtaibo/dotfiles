{ pkgs, ... }:
let
  # The Predator's combo jack (Realtek ALC295) can tell something is plugged
  # in but not whether it has a mic: "Headset Mic" is a phantom jack, so
  # PipeWire keeps recording from the internal mic, one point higher in
  # priority. These paths are PipeWire's own with the headset mic above the
  # internal one. It's only offered while the jack has something plugged
  # in, so the internal mic comes back when the headset comes out.
  #
  # ACP also merges every gain stage of a mic into one volume, so its 100 %
  # was +60 dB (Capture +30, Boost +30): the converter clipped on any voice,
  # which sounded saturated with words cut off. Both mics leave the boost at
  # 0 dB and stop Capture at step 49 (+20 dB): a loud voice peaks around
  # -11 dBFS, and the mic chain brings it up from there.
  acpPaths = pkgs.runCommand "acp-paths-headset-first" { } ''
    cp -r ${pkgs.pipewire}/share/alsa-card-profile/mixer/paths $out
    chmod -R u+w $out
    cd $out
    sed -i 's/^priority = 88$/priority = 90/' analog-input-headset-mic.conf
    grep -q '^priority = 90$' analog-input-headset-mic.conf
    for f in analog-input-headset-mic.conf analog-input-internal-mic.conf; do
      sed -i -E \
        -e '/^\[Element Capture\]$/a volume-limit = 49' \
        -e '/^\[Element (Headset|Internal) Mic Boost\]$/,/^$/ s/^volume = merge$/volume = zero/' \
        $f
      grep -q '^volume-limit = 49$' $f
      grep -A3 -E '^\[Element (Headset|Internal) Mic Boost\]$' $f | grep -q '^volume = zero$'
    done
  '';
in {
  # ACP runs inside WirePlumber, which reads the paths from here.
  systemd.user.services.wireplumber.environment.ACP_PATHS_DIR = "${acpPaths}";

  # The shared mic chain (modules/nixos/mic-filter.nix) on the laptop's own
  # card, so it follows whichever mic is active.
  services.pipewire.extraConfig.pipewire."60-mic-filter" = import ../../modules/nixos/mic-filter.nix {
    inherit pkgs;
    name = "mic_filter";
    description = "Mic (filtered)";
    target = "alsa_input.pci-0000_00_1f.3.analog-stereo";
  };
}
