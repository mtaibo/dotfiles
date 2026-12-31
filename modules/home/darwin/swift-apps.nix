# Single-file Swift utility apps compiled into ~/Applications/<Name>.app via
# Xcode's swiftc (keeping a stable path between unrelated rebuilds so macOS
# preserves Accessibility permissions) and run as launchd user agents:
# - NoiseToggle: F5 toggles AirPods Noise Cancellation / Transparency.
# - MiddleClick: a three-finger tap in Firefox is a middle click (closes tabs).
# - ScreenOff:   ⌃⌥⌘B blacks out the screen and blocks input until Touch ID.
{ config, lib, ... }:
let
  apps = [
    {
      name = "NoiseToggle";
      agent = "noise-toggle";
      src = ../../../assets/macos/noise-toggle/main.swift;
    }
    {
      name = "MiddleClick";
      agent = "middle-click";
      src = ../../../assets/macos/middle-click/main.swift;
    }
    {
      name = "ScreenOff";
      agent = "screen-off";
      src = ../../../assets/macos/screen-off/main.swift;
    }
  ];

  mkApp = { name, agent, src }:
    let
      app = "${config.home.homeDirectory}/Applications/${name}.app";
      bundleId = "com.migueltaibo.${name}";
    in {
      activation = lib.nameValuePair "build${name}" (
        lib.hm.dag.entryBetween [ "setupLaunchAgents" ] [ "writeBoundary" ] ''
          if [ "$(cat "${app}/Contents/Resources/source" 2>/dev/null)" != "${src}" ]; then
            if [ -n "''${DRY_RUN:-}" ]; then
              echo "would build ${name}" >&2
            else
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
                mkdir -p "$(dirname "${app}")"
                rm -rf "${app}"
                mv "$tmp/${name}.app" "${app}"
                /bin/launchctl kickstart -k "gui/$(id -u)/org.nix-community.home.${agent}" 2>/dev/null || true
              else
                echo "warning: ${name} could not be built" >&2
              fi
              rm -rf "$tmp"
            fi
          fi
        ''
      );

      launchd = lib.nameValuePair agent {
        enable = true;
        config = {
          ProgramArguments = [ "${app}/Contents/MacOS/${name}" ];
          RunAtLoad = true;
          KeepAlive = true;
          ProcessType = "Interactive";
        };
      };
    };

  built = map mkApp apps;
in {
  home.activation = builtins.listToAttrs (map (a: a.activation) built);
  launchd.agents = builtins.listToAttrs (map (a: a.launchd) built);
}
