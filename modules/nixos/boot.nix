{ config, pkgs, lib, ... }: {
  options.dotfiles.boot.windows = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = ''
      Whether this host dual-boots Windows. Controls the hardware clock
      (local time for Windows, UTC otherwise) and cleans up stale Windows
      boot entries when disabled.
    '';
  };

  config = {
    boot.loader = {
      systemd-boot.enable = lib.mkForce false;
      efi = {
        canTouchEfiVariables = true;
        efiSysMountPoint = "/boot";
      };
    };

    boot.lanzaboote = {
      enable = true;
      pkiBundle = "/var/lib/sbctl";
      configurationLimit = 2;
      # Disable auto-discovery of other OS loaders so hosts that dual-boot
      # Windows only show their own signed static entry.
      settings.auto-entries = false;
    };

    # Remove any leftover static Windows entry on NixOS-only hosts. Hosts with
    # Windows (hosts/laptop/windows-boot.nix) override this script.
    system.activationScripts.windowsBootEntry = lib.mkIf (!config.dotfiles.boot.windows) ''
      if ${pkgs.util-linux}/bin/mountpoint -q /boot; then
        rm -f /boot/loader/entries/windows.conf
      fi
    '';

    # Windows occasionally puts "Windows Boot Manager" first in the firmware
    # boot order. Keep "Linux Boot Manager" (systemd-boot / lanzaboote) first
    # on every rebuild and boot; writes nothing when it already is.
    system.activationScripts.linuxBootManagerFirst = lib.stringAfter [ "specialfs" ] ''
      if [ -d /sys/firmware/efi/efivars ]; then (
        PATH=${lib.makeBinPath (with pkgs; [ coreutils gnused gnugrep efibootmgr ])}
        entries=$(efibootmgr 2>/dev/null || true)
        linux=$(printf '%s\n' "$entries" | sed -n 's/^Boot\([0-9A-Fa-f]\{4\}\)\*\{0,1\} Linux Boot Manager\([[:space:]].*\)\{0,1\}$/\1/p' | head -n1)
        order=$(printf '%s\n' "$entries" | sed -n 's/^BootOrder: //p')
        if [ -n "$linux" ] && [ "''${order%%,*}" != "$linux" ]; then
          rest=$(printf '%s\n' "$order" | tr ',' '\n' | grep -vix "$linux" | paste -sd, -)
          efibootmgr -q -o "$linux''${rest:+,$rest}" || true
        fi
      ) fi
    '';

    system.nixos.label = "";

    environment.systemPackages = [ pkgs.sbctl pkgs.efibootmgr ];

    # Windows keeps the hardware clock in local time; NixOS-only hosts use UTC.
    time.hardwareClockInLocalTime = config.dotfiles.boot.windows;

    boot.consoleLogLevel = 0;
    boot.initrd.verbose = false;
    boot.kernelParams = [
      "quiet"
      "splash"
      "boot.shell_on_fail"
      "loglevel=3"
      "rd.systemd.show_status=false"
      "rd.udev.log_level=3"
      "udev.log_priority=3"
    ];
  };
}
