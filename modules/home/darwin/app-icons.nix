# kitty's and Thunderbird's icons, in the layered format macOS needs to turn them into
# glass like the rest of the Dock. AppIcon.icon opens in Icon Composer; after changing
# it, compile it again from its folder in assets/macos/icons:
#   xcrun actool AppIcon.icon --compile . --app-icon AppIcon --platform macosx \
#     --minimum-deployment-target 26.0 --output-partial-info-plist /dev/null && rm AppIcon.icns
{ config, lib, pkgs, ... }:
let
  icons = ../../../assets/macos/icons;
  apps = {
    kitty = "kitty";
    Thunderbird = "thunderbird";
  };

  # Info.plist can be a link to the original package, so it's replaced, not edited.
  setIcon = app: ''
    contents="$out/Applications/${app}.app/Contents"
    cp ${icons}/${apps.${app}}/Assets.car "$contents/Resources/Assets.car"
    sed '0,/<dict>/s//<dict>\n\t<key>CFBundleIconName<\/key>\n\t<string>AppIcon<\/string>/' \
      "$contents/Info.plist" > Info.plist
    grep -q CFBundleIconName Info.plist
    rm "$contents/Info.plist"
    cp Info.plist "$contents/Info.plist"
  '';

  dir = "$HOME/${config.targets.darwin.copyApps.directory}";
in {
  # On top of the package thunderbird.nix chooses.
  options.programs.thunderbird.package = lib.mkOption {
    apply = package: package.overrideAttrs (old: {
      buildCommand = old.buildCommand + ''
        cd "$NIX_BUILD_TOP"
        ${setIcon "Thunderbird"}
      '';
    });
  };

  config = {
    # A copy, so that kitty isn't compiled from source for its icon.
    programs.kitty.package = pkgs.runCommand "kitty-${pkgs.kitty.version}" {
      inherit (pkgs.kitty) version meta;
    } ''
      cp -R ${pkgs.kitty} $out
      chmod -R u+w $out
      ${setIcon "kitty"}
    '';

    # The Dock keeps the old icon until the app looks modified and it starts again.
    home.activation.findChangedIcons = lib.hm.dag.entryBetween [ "copyApps" ] [ "writeBoundary" ] ''
      changedIcons=()
      ${lib.concatMapStrings (app: ''
        cmp -s ${icons}/${apps.${app}}/Assets.car "${dir}/${app}.app/Contents/Resources/Assets.car" \
          || changedIcons+=("${dir}/${app}.app")
      '') (lib.attrNames apps)}
    '';
    home.activation.refreshChangedIcons = lib.hm.dag.entryAfter [ "copyApps" ] ''
      if [ "''${#changedIcons[@]}" -gt 0 ]; then
        run touch "''${changedIcons[@]}"
        run /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "''${changedIcons[@]}"
        run /usr/bin/killall Dock || true
      fi
    '';
  };
}
