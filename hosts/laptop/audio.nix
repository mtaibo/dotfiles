# Laptop audio: Realtek ALC295 combo jack ACP priority (headset mic above
# internal mic, clamped gain) and shared PipeWire mic filter chain.
{ pkgs, ... }:
let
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
  systemd.user.services.wireplumber.environment.ACP_PATHS_DIR = "${acpPaths}";

  services.pipewire.extraConfig.pipewire."60-mic-filter" = import ../../modules/nixos/lib/mic-filter.nix {
    inherit pkgs;
    name = "mic_filter";
    description = "Mic (filtered)";
    target = "alsa_input.pci-0000_00_1f.3.analog-stereo";
  };
}
