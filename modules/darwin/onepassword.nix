# 1Password: the app (it only works from /Applications), `op`, and an icon that
# macOS turns into glass like the rest of the Dock's. For that it has to be
# inside the app: one pasted on top, as in Finder's Get Info, stays as it is.
# Changing it breaks the seal of the app's files, not the signature of its
# programs, which is what Touch ID, `op` and the browser look at.
#
# The app updates itself, and a new version converts its data so that an older
# one may not read it. So it's copied here instead of with nix-darwin's own
# module, which would put the older one back: only when it's missing or older.
{ lib, pkgs, pkgsUnstable, ... }:
let
  app = pkgsUnstable._1password-gui;
  # Drawn and compiled like the others in modules/home/darwin/app-icons.nix, but
  # named Icon: it's the name the app asks for.
  icon = ../../assets/macos/icons/1password/Assets.car;
in {
  programs._1password.enable = true;

  system.activationScripts.postActivation.text = lib.mkAfter ''
    app="/Applications/1Password.app"
    installed=$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist" 2>/dev/null) || installed=0
    newest=$(printf '%s\n' "$installed" ${app.version} | ${pkgs.coreutils}/bin/sort -V | ${pkgs.coreutils}/bin/tail -n 1)
    if [ "$newest" != "$installed" ]; then
      echo "installing 1Password ${app.version}..." >&2
      ${pkgs.rsync}/bin/rsync --archive --checksum --delete --chmod=-w --no-owner --no-group \
        "${app}/Applications/1Password.app/" "$app"
    fi

    # Every new version brings its own icon back. macOS keeps showing the old one
    # until it's told, and the Dock until it starts again.
    if ! /usr/bin/cmp -s ${icon} "$app/Contents/Resources/Assets.car"; then
      if /usr/bin/install -m 644 ${icon} "$app/Contents/Resources/Assets.car"; then
        /usr/bin/xattr -d com.apple.FinderInfo "$app" 2>/dev/null || true
        /usr/bin/touch "$app"
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app" || true
        /usr/bin/killall Dock || true
      else
        echo "warning: 1Password's icon could not be set" >&2
      fi
    fi
  '';
}
