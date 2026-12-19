# Builds a one-file Swift app into ~/Applications/<name>.app from Home Manager
# activation, with Xcode's swiftc. Not built in the Nix store on purpose: the
# app has to keep its path and signature between rebuilds, or macOS forgets
# permissions like Accessibility. Only recompiled when the source changes.
{ lib, config }:
{ name, src, agent ? null }:
let
  app = "${config.home.homeDirectory}/Applications/${name}.app";
  bundleId = "com.migueltaibo.${name}";
in {
  path = "${app}/Contents/MacOS/${name}";

  activation = lib.hm.dag.entryBetween [ "setupLaunchAgents" ] [ "writeBoundary" ] ''
    if [ "$(cat "${app}/Contents/Resources/source" 2>/dev/null)" != "${src}" ]; then
      echo "building ${name}..." >&2
      tmp=$(mktemp -d)
      mkdir -p "$tmp/${name}.app/Contents/MacOS" "$tmp/${name}.app/Contents/Resources"
      cat > "$tmp/${name}.app/Contents/Info.plist" <<PLIST
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0"><dict>
      <key>CFBundleIdentifier</key><string>${bundleId}</string>
      <key>CFBundleName</key><string>${name}</string>
      <key>CFBundleExecutable</key><string>${name}</string>
      <key>CFBundlePackageType</key><string>APPL</string>
      <key>LSUIElement</key><true/>
    </dict></plist>
    PLIST
      if /usr/bin/swiftc -O -o "$tmp/${name}.app/Contents/MacOS/${name}" ${src} \
        && echo "${src}" > "$tmp/${name}.app/Contents/Resources/source" \
        && /usr/bin/codesign --force --sign - --identifier ${bundleId} "$tmp/${name}.app"; then
        $DRY_RUN_CMD mkdir -p "$(dirname "${app}")"
        $DRY_RUN_CMD rm -rf "${app}"
        $DRY_RUN_CMD mv "$tmp/${name}.app" "${app}"
        ${lib.optionalString (agent != null) ''
          $DRY_RUN_CMD /bin/launchctl kickstart -k "gui/$(id -u)/org.nix-community.home.${agent}" 2>/dev/null || true
        ''}
      else
        echo "warning: ${name} could not be built" >&2
      fi
      rm -rf "$tmp"
    fi
  '';
}
