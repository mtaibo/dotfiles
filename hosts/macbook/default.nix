{ pkgs, inputs, ... }:
let
  androidSdk = (pkgs.androidenv.composeAndroidPackages {
    platformVersions = [ "35" ];
    buildToolsVersions = [ "35.0.0" ];
    includeEmulator = true;
    includeSystemImages = true;
    systemImageTypes = [ "google_apis" ];
    abiVersions = [ "arm64-v8a" ];
  }).androidsdk;

  # Apple's SF Mono with Fira Code's ligatures and Nerd Font icons. Marking
  # isFixedPitch = 1 makes macOS report it as monospaced so Kitty loads it.
  sfMonoLiga = pkgs.runCommand "sf-mono-liga" {
    nativeBuildInputs = [ (pkgs.python3.withPackages (p: [ p.fonttools ])) ];
  } ''
    mkdir -p $out/share/fonts/opentype
    python3 - ${inputs.sf-mono-liga}/*.otf <<EOF
    import os, sys
    from fontTools.ttLib import TTFont
    for path in sys.argv[1:]:
        font = TTFont(path)
        font["post"].isFixedPitch = 1
        font["CFF "].cff.topDictIndex[0].isFixedPitch = 1
        font.save(os.path.join("$out/share/fonts/opentype", os.path.basename(path)))
    EOF
  '';
in {
  imports = [
    ../../modules/darwin/batt.nix
    ../../modules/darwin/lid-closed.nix
    ../../modules/darwin/nix-cleanup.nix
  ];

  nixpkgs.hostPlatform = "aarch64-darwin";
  system.stateVersion = 5;
  networking.hostName = "macbook";

  nix.enable = false;
  nixpkgs.config.allowUnfree = true;
  nixpkgs.config.android_sdk.accept_license = true;
  nixpkgs.config.permittedInsecurePackages = [
    "lima-full-1.2.2"
    "lima-additional-guestagents-1.2.2"
  ];

  fonts.packages = with pkgs; [
    nerd-fonts.fira-code
    sfMonoLiga
  ];

  environment.systemPackages = with pkgs; [
    colima
    docker-client
    xcodegen
    androidSdk
    # Required by Antigravity /browser (Chrome DevTools MCP does not support Firefox).
    google-chrome
    # Game streaming client for the desktop's Sunshine.
    moonlight-qt
    # GTA VI viewer: hours, sessions and backups from Store; plays through Moonlight.
    (pkgs.callPackage ../../tools/gta6/package.nix { })
  ];

  # 1Password's app (it only works from /Applications) and `op`.
  programs._1password.enable = true;
  programs._1password-gui.enable = true;

  environment.variables.ANDROID_HOME = "${androidSdk}/libexec/android-sdk";

  # Rosetta, for Intel-only toolchains (Arduino, etc.).
  system.activationScripts.postActivation.text = ''
    if [ ! -f /Library/Apple/usr/libexec/oah/libRosettaRuntime ]; then
      echo "installing Rosetta..." >&2
      /usr/sbin/softwareupdate --install-rosetta --agree-to-license \
        || echo "warning: Rosetta could not be installed" >&2
    fi
  '';
}
