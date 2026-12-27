# `gta6`: terminal launcher for GTA VI on larp (menu, playtime, save backups);
# without the game installed (Mac, Pi), a viewer of what the desktop publishes.
{ lib, stdenv, rustPlatform, makeWrapper, gnutar, gzip, libnotify }:

rustPlatform.buildRustPackage {
  pname = "gta6";
  version = "0.1.0";
  src = lib.cleanSourceWith {
    src = ./.;
    filter = path: _: baseNameOf path != "target";
  };
  cargoLock.lockFile = ./Cargo.lock;
  nativeBuildInputs = [ makeWrapper ];
  # tar/gzip for backups, notify-send for unlocked achievements (Linux);
  # systemd-run, gamemoderun, hyprctl and tpcloud come
  # from the user's PATH, which the game's systemd unit inherits.
  postInstall = ''
    wrapProgram $out/bin/gta6 --suffix PATH : ${lib.makeBinPath ([ gnutar gzip ] ++ lib.optional stdenv.isLinux libnotify)}
  '';
  meta.mainProgram = "gta6";
}
