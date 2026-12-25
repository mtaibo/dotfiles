# Easy Anti-Cheat Linux v2 boot path: boots NixOS userspace on Bazzite's
# Universal Blue-signed kernel and signed open NVIDIA modules via Fedora's
# Microsoft-signed shim and GRUB (`NixOS EAC` specialisation).
#
# Shared by desktop and laptop. Unsigned out-of-tree modules (desktop's it87,
# laptop's acer-wmi) have host-specific EAC fallbacks next to those modules.
{ config, lib, pkgs, inputs, ... }:
let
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

  # Sets BootNext (next boot only) to the "NixOS EAC" entry.
  bootOnce = pkgs.writeShellApplication {
    name = "boot-once";
    runtimeInputs = [ config.system.build.eacnix.eacnix-boot ];
    text = ''
      case "''${1:-}" in
        eac) exec eacnix-boot next --label ${lib.escapeShellArg config.eacnix.boot.label} ;;
        *) echo "usage: boot-once eac" >&2; exit 2 ;;
      esac
    '';
  };
in {
  imports = [ inputs.eacnix.nixosModules.default ];

  options.dotfiles.eac.bootOnce = lib.mkOption {
    type = lib.types.package;
    readOnly = true;
    default = bootOnce;
    description = "Helper package used by launchers to schedule a one-shot EAC reboot.";
  };

  config = {
    nixpkgs.config.nvidia.acceptLicense = true;

    eacnix = {
      enable = true;
      vendor = "bazzite";
      nvidia.enable = lib.elem "nvidia" config.services.xserver.videoDrivers;
      boot.addToBootOrder = true;
      boot.timeout = 0;
    };

    specialisation.eac.configuration = {
      hardware.nvidia.package = lib.mkIf config.eacnix.nvidia.enable (lib.mkOverride 40 bazziteNvidia);
      boot.kernelParams = [
        "sysctl.kernel.kexec_load_disabled=1"
        "boot.panic_on_fail"
        "panic=10"
      ];
      systemd.enableEmergencyMode = false;
      environment.etc.specialisation.text = "eac";
    };

    security.sudo.extraRules = [{
      groups = [ "wheel" ];
      commands = [{
        command = "${bootOnce}/bin/boot-once";
        options = [ "NOPASSWD" ];
      }];
    }];

    # EAC Linux v2 runtime requirements inside UMU's Steam Runtime container.
    services.flatpak.enable = true;
    systemd.packages = [ pkgs.hyprpolkitagent ];
    systemd.user.services.hyprpolkitagent.wantedBy = [ "graphical-session.target" ];

    # Mirror EAC's self-installed units from /usr/lib/systemd/system into systemd.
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
  };
}
