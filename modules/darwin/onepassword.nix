# 1Password: the app (it only works from /Applications), `op`, and its icon with
# the glass of the rest of the Dock. The app is signed and needs to stay so for
# Touch ID and the browser, so the icon goes on top, like one pasted in Finder's
# Get Info, and not inside. The drawing is made for the Dock with clear icons: in
# Finder, or with another style of icons, its colours look odd.
{ pkgs, ... }:
let
  icon = pkgs.runCommand "1password-icon.png" { nativeBuildInputs = [ pkgs.librsvg ]; } ''
    rsvg-convert -w 1024 ${../../assets/macos/icons/1password/icon.svg} -o $out
  '';
in {
  programs._1password.enable = true;
  programs._1password-gui.enable = true;

  # Every update copies the app again, without it.
  system.activationScripts.postActivation.text = ''
    if /usr/bin/osascript -l JavaScript - "/Applications/1Password.app" ${icon} > /dev/null <<'EOF'
    ObjC.import("AppKit");
    function run([app, icon]) {
      const image = $.NSImage.alloc.initWithContentsOfFile(icon);
      if (!$.NSWorkspace.sharedWorkspace.setIconForFileOptions(image, app, 0)) {
        throw new Error("icon not set");
      }
    }
    EOF
    then
      # The Dock keeps the old one until it starts again.
      if [ "$(cat /var/db/1password-icon 2>/dev/null)" != ${icon} ]; then
        echo ${icon} > /var/db/1password-icon
        /usr/bin/killall Dock || true
      fi
    else
      echo "warning: 1Password's icon could not be set" >&2
    fi
  '';
}
