# A black screen from the firmware logo to the login screen: no boot menu,
# no kernel, stage 1/2 or activation text. Was part of boot-menu.nix (rEFInd)
# until the menu was turned off with Windows (2026-12-11).
{ pkgs, ... }:
let
  # Plymouth theme that only paints the screen black. Its .plymouth file
  # points at the store; NixOS's module rewrites those paths when it copies
  # the theme into the initrd.
  plymouthBlank = pkgs.runCommandLocal "plymouth-theme-blank" { } ''
    dir=$out/share/plymouth/themes/blank
    mkdir -p $dir
    printf '%s\n' \
      '[Plymouth Theme]' \
      'Name=Blank' \
      'Description=A black screen' \
      'ModuleName=script' \
      "" \
      '[script]' \
      "ImageDir=$dir" \
      "ScriptFile=$dir/blank.script" > $dir/blank.plymouth
    printf '%s\n' \
      'Window.SetBackgroundTopColor(0, 0, 0);' \
      'Window.SetBackgroundBottomColor(0, 0, 0);' > $dir/blank.script
  '';
in {
  # systemd-boot (lanzaboote) starts the newest generation without showing
  # its menu; holding Space while it starts opens it (older generations).
  boot.loader.timeout = 0;

  # boot.nix already passes quiet/splash and low log levels.
  stylix.targets.plymouth.enable = false; # its theme shows a logo
  boot.plymouth = {
    enable = true;
    theme = "blank";
    themePackages = [ plymouthBlank ];
  };
}
