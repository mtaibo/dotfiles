# Easy Anti-Cheat Linux v2 boot path (for Fortnite via Proton) and launcher.
#
# Standard NixOS + lanzaboote builds kernels and NVIDIA modules locally and
# signs them with our own sbctl keys, which Epic's EAC Linux v2 rejects.
# eacnix adds a separate `eac` specialisation and UEFI boot entry ("NixOS EAC")
# that boots our NixOS userspace on Bazzite's Universal Blue-signed kernel and
# signed open NVIDIA modules through Fedora's Microsoft-signed shim and GRUB,
# leaving our normal Lanzaboote and Windows 11 entries untouched.
#
# Shared by desktop and laptop. Locally built kernel modules (the desktop's
# it87, the laptop's acer-wmi) are unsigned, so eacnix leaves them out of the
# eac boot; host-specific fallbacks live next to those modules.
#
# Needs Secure Boot on in the firmware (with Microsoft's keys enrolled next to
# ours), TPM 2.0 and VT-d.
#
# First-time MOK enrollment (once):
#   sudo eacnix-enroll-mok
#   sudo eac-reboot          # confirm "Enroll MOK" in MokManager
#   sudo eacnix-check        # verify every EAC v2 requirement on the eac boot
{ config, lib, pkgs, inputs, ... }:
let
  # From unstable: >= 2.22.4 (25.11 ships 2.20.1).
  heroic = inputs.nixpkgs-unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system}.heroic;

  # NixOS 25.11's nvidia-x11 builder still tries to compile the proprietary
  # kernel module (requiring kernel.dev / kernel.moduleBuildDependencies),
  # which Bazzite's binary vendor kernel does not have. With open = true,
  # NixOS only loads passthru.open (Universal Blue's signed modules), so skip
  # the unused kernel build while keeping native 25.11 userspace and firmware.
  eacnixPkgs = import "${inputs.eacnix}/pkgs" { inherit pkgs; };
  bazziteNvidia = eacnixPkgs.bazzite-nvidia.overrideAttrs (old: {
    kernel = null;
    makeFlags = [ ];
    disallowedReferences = [ ];
    nativeBuildInputs = with pkgs; [ perl nukeReferences which libarchive jq ];
    dontBuild = true;
    preInstall = lib.optionalString ((old.preInstall or null) != null) old.preInstall + "\nmkdir -p kernel\n";
    # 25.11's builder only copies firmware/gsp*.bin; 615.x also needs ucodes_*.bin.
    postInstall = lib.optionalString ((old.postInstall or null) != null) old.postInstall + ''
      if [ -n "$firmware" ]; then
        install -Dm644 -t "$firmware/lib/firmware/nvidia/$version" firmware/*.bin
      fi
    '';
  });
in {
  imports = [ inputs.eacnix.nixosModules.default ];

  nixpkgs.config.nvidia.acceptLicense = true;

  eacnix = {
    enable = true;
    vendor = "bazzite";
    # Only where NixOS installs NVIDIA's driver (the laptop's gpu.nix is optional).
    nvidia.enable = lib.elem "nvidia" config.services.xserver.videoDrivers;
    boot.addToBootOrder = true;
  };

  specialisation.eac.configuration = {
    hardware.nvidia.package = lib.mkIf config.eacnix.nvidia.enable (lib.mkOverride 40 bazziteNvidia);
    # EAC Linux v2 checks for `sysctl.kernel.kexec_load_disabled=1` on the
    # measured kernel cmdline at boot (not only via runtime sysctl).
    boot.kernelParams = [ "sysctl.kernel.kexec_load_disabled=1" ];
  };

  # Heroic Games Launcher for Epic Games / Fortnite via Proton, plus AppImage
  # support in case Epic's official Linux Launcher preview AppImage is used.
  #
  # EAC Linux v2 inside UMU's Steam Runtime container (pressure-vessel) needs
  # `flatpak-session-helper` (from services.flatpak) or a running Steam client
  # to run its host service installer, and a Polkit auth agent (hyprpolkitagent)
  # so `pkexec` can prompt for root privileges on Hyprland.
  # With PRIME offload (laptop) everything runs on the Intel GPU unless asked:
  # Heroic, and the games it starts, always run on the NVIDIA card.
  environment.systemPackages = [
    (if config.hardware.nvidia.prime.offload.enable then
      pkgs.symlinkJoin {
        name = "heroic-nvidia-${heroic.version}";
        paths = [ heroic ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          wrapProgram $out/bin/heroic \
            --set __NV_PRIME_RENDER_OFFLOAD 1 \
            --set __NV_PRIME_RENDER_OFFLOAD_PROVIDER NVIDIA-G0 \
            --set __GLX_VENDOR_LIBRARY_NAME nvidia \
            --set __VK_LAYER_NV_optimus NVIDIA_only
        '';
      }
    else heroic)
  ];
  services.flatpak.enable = true;
  systemd.packages = [ pkgs.hyprpolkitagent ];
  systemd.user.services.hyprpolkitagent.wantedBy = [ "graphical-session.target" ];

  # EAC's Linux v2 setup detects `/usr` as writable on NixOS and writes its
  # systemd units and `sockets.target.d` drop-in into `/usr/lib/systemd/system`,
  # which neither exists nor is searched by NixOS's systemd. Create it and
  # mirror its units into `/run/systemd/generator` on boot and `daemon-reload`.
  systemd.tmpfiles.rules = [
    "d /usr/lib/systemd/system 0755 root root -"
    "d /usr/libexec 0755 root root -"
  ];
  systemd.generators.usr-lib-systemd-units = pkgs.writeShellScript "usr-lib-systemd-units" ''
    set -eu
    src=/usr/lib/systemd/system
    dst="$1"
    [ -d "$src" ] || exit 0
    for item in "$src"/*; do
      [ -e "$item" ] || continue
      name=$(${pkgs.coreutils}/bin/basename "$item")
      if [ -d "$item" ]; then
        ${pkgs.coreutils}/bin/mkdir -p "$dst/$name"
        for sub in "$item"/*; do
          [ -e "$sub" ] || continue
          ${pkgs.coreutils}/bin/ln -sfn "$sub" "$dst/$name/$(${pkgs.coreutils}/bin/basename "$sub")"
        done
      else
        ${pkgs.coreutils}/bin/ln -sfn "$item" "$dst/$name"
      fi
    done
  '';

  programs.appimage = {
    enable = true;
    binfmt = true;
  };
}
