# Dual-boot Windows 11 from a separate EFI partition via a signed EDK2 UEFI
# shell whose startup.nsh chainloads Windows' own bootmgfw.efi.
{ config, lib, pkgs, ... }:
let
  shellDir = "/boot/EFI/edk2-uefi-shell";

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
  dotfiles.boot.windows = true;

  fileSystems."/mnt/windows-esp" = {
    device = config.dotfiles.windowsEsp;
    fsType = "vfat";
    options = [ "ro" "nofail" "umask=0077" ];
  };

  system.activationScripts.windowsBootEntry = lib.mkForce ''
    if ${pkgs.util-linux}/bin/mountpoint -q /boot; then
      mkdir -p /boot/loader/entries ${shellDir}
      cp ${pkgs.edk2-uefi-shell}/shell.efi ${shellDir}/shell.efi
      cp ${startup} ${shellDir}/startup.nsh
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
      rm -rf /boot/EFI/Microsoft
    fi
  '';
}
