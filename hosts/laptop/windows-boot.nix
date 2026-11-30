# Windows' EFI partition is usually 100 MB, too small for lanzaboote, so NixOS
# boots from its own. systemd-boot only starts loaders on its own partition,
# and a copy of Windows' boot manager started from there doesn't match its
# boot configuration (BCD): Windows falls into the recovery screen. So the
# "Windows 11" entry starts the EDK2 UEFI shell instead, which can reach every
# partition: its startup.nsh finds Windows' own boot manager and starts it
# from Windows' partition, the way the firmware would.
{ config, lib, pkgs, ... }:
let
  shellDir = "/boot/EFI/edk2-uefi-shell";

  # Only Windows' partition has the boot manager, once the old copy is gone.
  startup = pkgs.writeText "startup.nsh" ''
    @echo -off
    for %i in FS0 FS1 FS2 FS3 FS4 FS5 FS6 FS7 FS8 FS9
      if exist %i:\EFI\Microsoft\Boot\bootmgfw.efi then
        %i:\EFI\Microsoft\Boot\bootmgfw.efi
      endif
    endfor
    echo "No encuentro el gestor de arranque de Windows (EFI\Microsoft\Boot\bootmgfw.efi)."
  '';
in lib.mkIf (config.dotfiles.windowsEsp != null) {
  # Not needed to boot; handy to look at what Windows' partition holds.
  fileSystems."/mnt/windows-esp" = {
    device = config.dotfiles.windowsEsp;
    fsType = "vfat";
    options = [ "ro" "nofail" "umask=0077" ];
  };

  # Replaces the desktop's entry (Windows on the same partition as NixOS).
  # -delay 0: run startup.nsh (next to shell.efi) without the 5 s countdown.
  system.activationScripts.windowsBootEntry = lib.mkForce ''
    mkdir -p /boot/loader/entries ${shellDir}
    cp ${pkgs.edk2-uefi-shell}/shell.efi ${shellDir}/shell.efi
    cp ${startup} ${shellDir}/startup.nsh
    # With Secure Boot on, the firmware only starts what these keys signed
    # (lanzaboote signs its own files, not this one).
    if [ -f /var/lib/sbctl/keys/db/db.key ]; then
      ${pkgs.sbsigntool}/bin/sbsign \
        --key /var/lib/sbctl/keys/db/db.key --cert /var/lib/sbctl/keys/db/db.pem \
        --output ${shellDir}/shell.efi ${shellDir}/shell.efi >/dev/null
    fi
    cp ${pkgs.writeText "windows.conf" ''
      title Windows 11
      sort-key windows
      efi /EFI/edk2-uefi-shell/shell.efi
      options -nointerrupt -noversion -delay 0
    ''} /boot/loader/entries/windows.conf
    # The old copy of Windows' boot manager: the shell would find it first.
    rm -rf /boot/EFI/Microsoft
  '';
}
