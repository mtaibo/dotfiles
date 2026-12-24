{ config, pkgs, lib, ... }: {
  options.dotfiles.boot.firstEntry = lib.mkOption {
    type = lib.types.str;
    default = "Linux Boot Manager";
    description = ''
      Firmware boot entry kept first in BootOrder: systemd-boot's menu
      unless a host has another menu (the desktop's rEFInd, boot-menu.nix).
      Falls back to "Linux Boot Manager" while that entry doesn't exist.
    '';
  };

  options.dotfiles.boot.windows = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = ''
      A "Windows 11" entry in systemd-boot's menu. Off on a host without
      Windows: its entry file is removed instead.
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
      # Disable auto-discovery of other OS loaders (Windows), otherwise it
      # would show up a second time at the bottom of the menu alongside the
      # static entry added below.
      settings.auto-entries = false;
    };

    # Lanzaboote has no equivalent of systemd-boot's `extraEntries`, so add a
    # static boot entry for Windows ourselves. Its sort-key ("windows") sorts
    # alphabetically after lanzaboote's own sort-key ("lanza"), which is what
    # puts Windows below every NixOS generation in the menu.
    system.activationScripts.windowsBootEntry =
      if config.dotfiles.boot.windows then ''
        mkdir -p /boot/loader/entries
        cp ${pkgs.writeText "windows.conf" ''
          title Windows 11
          sort-key windows
          efi /EFI/Microsoft/Boot/bootmgfw.efi
        ''} /boot/loader/entries/windows.conf
      '' else ''
        rm -f /boot/loader/entries/windows.conf
      '';

    # The menu (NixOS + Windows) only shows when the firmware starts systemd-boot.
    # Windows puts its own "Windows Boot Manager" first in the firmware boot order
    # (on install and on some updates), and then the PC goes straight to Windows.
    # Put the menu (dotfiles.boot.firstEntry, "Linux Boot Manager" unless a host
    # picks another) back first on every rebuild and every NixOS boot; nothing
    # is written when it already is.
    # Activation runs with a bare PATH, so the tools it uses are given here, in
    # a subshell so the other activation snippets keep their own PATH.
    system.activationScripts.linuxBootManagerFirst = lib.stringAfter [ "specialfs" ] ''
      if [ -d /sys/firmware/efi/efivars ]; then (
        PATH=${lib.makeBinPath (with pkgs; [ coreutils gnused gnugrep efibootmgr ])}
        efi=efibootmgr
        entries=$($efi 2>/dev/null || true)
        entry() { printf '%s\n' "$entries" | sed -n "s/^Boot\([0-9A-Fa-f]\{4\}\)\*\{0,1\} $1\([[:space:]].*\)\{0,1\}\$/\1/p" | head -n1; }
        linux=$(entry ${lib.escapeShellArg config.dotfiles.boot.firstEntry})
        [ -n "$linux" ] || linux=$(entry "Linux Boot Manager")
        order=$(printf '%s\n' "$entries" | sed -n 's/^BootOrder: //p')
        if [ -n "$linux" ] && [ "''${order%%,*}" != "$linux" ]; then
          rest=$(printf '%s\n' "$order" | tr ',' '\n' | grep -vix "$linux" | paste -sd, -)
          $efi -q -o "$linux''${rest:+,$rest}" || true
        fi
      ) fi
    '';

    system.nixos.label = "";

    environment.systemPackages = [ pkgs.sbctl pkgs.efibootmgr ];

    # Windows keeps the hardware clock in local time; without it, UTC.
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
