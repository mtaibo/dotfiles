# kitty's name with a capital, and the icons of kitty, Thunderbird and Firefox (copied in
# firefox-darwin.nix) in the layered format macOS needs to turn them into glass like the
# rest of the Dock. AppIcon.icon opens in Icon Composer; after changing it, compile a copy
# in a new folder (actool reuses old results by path) and bring back only Assets.car:
#   xcrun actool AppIcon.icon --compile out --app-icon AppIcon --platform macosx \
#     --minimum-deployment-target 26.0 --output-partial-info-plist /dev/null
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

  # Every app with an icon from here, Firefox included.
  allIcons = apps // { Firefox = "firefox"; };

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
      sed -i -E '/<key>CFBundle(Display)?Name<\/key>/{n;s/kitty/Kitty/}' \
        "$out/Applications/kitty.app/Contents/Info.plist"
      [ "$(grep -c '<string>Kitty</string>' "$out/Applications/kitty.app/Contents/Info.plist")" = 2 ]
    '';

    # The Dock keeps the old icon and name until the app looks modified and it starts again.
    home.activation.findChangedIcons = lib.hm.dag.entryBetween [ "copyApps" ] [ "writeBoundary" ] ''
      changedIcons=()
      ${lib.concatMapStrings (app: ''
        cmp -s ${icons}/${allIcons.${app}}/Assets.car "${dir}/${app}.app/Contents/Resources/Assets.car" \
          || changedIcons+=("${dir}/${app}.app")
      '') (lib.attrNames allIcons)}
      cmp -s ${config.programs.kitty.package}/Applications/kitty.app/Contents/Info.plist "${dir}/kitty.app/Contents/Info.plist" \
        || changedIcons+=("${dir}/kitty.app")
    '';
    home.activation.refreshChangedIcons = lib.hm.dag.entryAfter [ "copyApps" ] ''
      # Every copy sets the date back to 1970, the one the old icons were cached with.
      run touch ${lib.concatMapStringsSep " " (app: ''"${dir}/${app}.app"'') (lib.attrNames allIcons)}
      if [ "''${#changedIcons[@]}" -gt 0 ]; then
        run /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "''${changedIcons[@]}"
        run /usr/bin/killall Dock || true
      fi
    '';
  };
}
