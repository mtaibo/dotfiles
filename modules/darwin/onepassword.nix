# 1Password: the app (it only works from /Applications), `op`, and an icon that
# macOS turns into glass like the rest of the Dock's. For that it has to be
# inside the app: one pasted on top, as in Finder's Get Info, stays as it is.
# Changing it breaks the seal of the app's files, not the signature of its
# programs, which is what Touch ID, `op` and the browser look at.
{ lib, pkgs, ... }:
let
  icon = pkgs.runCommand "1password.icns" { nativeBuildInputs = [ pkgs.librsvg pkgs.libicns ]; } ''
    for size in 16 32 128 256 512 1024; do
      rsvg-convert -w $size ${../../assets/macos/icons/1password/icon.svg} -o $size.png
    done
    png2icns $out 16.png 32.png 128.png 256.png 512.png 1024.png
  '';
in {
  programs._1password.enable = true;
  programs._1password-gui = {
    enable = true;
    package = pkgs._1password-gui.overrideAttrs (old: {
      installPhase = old.installPhase + ''
        install -m444 ${icon} "$out/Applications/1Password.app/Contents/Resources/icon.icns"
      '';
    });
  };

  # macOS keeps the old icon until it's told, and the Dock until it starts again.
  system.activationScripts.postActivation.text = lib.mkAfter ''
    if [ "$(cat /var/db/1password-icon 2>/dev/null)" != ${icon} ]; then
      app="/Applications/1Password.app"
      # The mark of an icon pasted on top, from before.
      /usr/bin/xattr -d com.apple.FinderInfo "$app" 2>/dev/null || true
      /usr/bin/touch "$app"
      /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app" || true
      echo ${icon} > /var/db/1password-icon
      /usr/bin/killall Dock || true
    fi
  '';
}
