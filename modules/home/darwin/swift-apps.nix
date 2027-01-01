# Single-file Swift utility apps compiled into ~/Applications/<Name>.app via
# Xcode's swiftc (keeping a stable path between unrelated rebuilds so macOS
# preserves Accessibility permissions) and run as launchd user agents:
# - NoiseToggle: F5 toggles AirPods Noise Cancellation / Transparency.
# - MiddleClick: a three-finger tap in Firefox is a middle click (closes tabs).
# - ScreenOff:   ⌃⌥⌘B blacks out the screen and blocks input until Touch ID.
# - CRC:         shows the notifications of `crc watch` (tools/crc) under its own
#   icon. It has no agent: crc runs it each time. The icon is compiled as
#   app-icons.nix explains.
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
    {
      name = "CRC";
      src = ../../../assets/macos/crc-notifier/main.swift;
      icon = ../../../assets/macos/icons/crc/Assets.car;
    }
  ];

  mkApp = { name, src, agent ? null, icon ? null }:
    let
      app = "${config.home.homeDirectory}/Applications/${name}.app";
      bundleId = "com.migueltaibo.${name}";
      # What it was built from: it is only built again when this changes.
      source = "${src}" + lib.optionalString (icon != null) " ${icon}";
    in {
      activation = lib.nameValuePair "build${name}" (
        lib.hm.dag.entryBetween [ "setupLaunchAgents" ] [ "writeBoundary" ] ''
          if [ "$(cat "${app}/Contents/Resources/source" 2>/dev/null)" != "${source}" ]; then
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
            ${lib.optionalString (icon != null) "<key>CFBundleIconName</key><string>AppIcon</string>"}
          </dict></plist>
          PLIST
              ${lib.optionalString (icon != null) ''cp ${icon} "$tmp/${name}.app/Contents/Resources/Assets.car"''}
              if /usr/bin/swiftc -O -o "$tmp/${name}.app/Contents/MacOS/${name}" ${src} \
                && echo "${source}" > "$tmp/${name}.app/Contents/Resources/source" \
                && /usr/bin/codesign --force --sign - --identifier ${bundleId} "$tmp/${name}.app"; then
                mkdir -p "$(dirname "${app}")"
                rm -rf "${app}"
                mv "$tmp/${name}.app" "${app}"
                ${lib.optionalString (agent != null)
                  ''/bin/launchctl kickstart -k "gui/$(id -u)/org.nix-community.home.${agent}" 2>/dev/null || true''}
              else
                echo "warning: ${name} could not be built" >&2
              fi
              rm -rf "$tmp"
            fi
          fi
        ''
      );

      launchd = lib.optional (agent != null) (lib.nameValuePair agent {
        enable = true;
        config = {
          ProgramArguments = [ "${app}/Contents/MacOS/${name}" ];
          RunAtLoad = true;
          KeepAlive = true;
          ProcessType = "Interactive";
        };
      });
    };

  built = map mkApp apps;
in {
  home.activation = builtins.listToAttrs (map (a: a.activation) built);
  launchd.agents = builtins.listToAttrs (lib.concatMap (a: a.launchd) built);
}
