# The wallpapers SUPER+W cycles through (modules/home/desktop/wallpaper.nix).
# Mostly dark, low-colour pictures that ship in nixpkgs (KDE Plasma, GNOME and
# NixOS artwork, all freely licensed), plus my own picks in assets/wallpapers/,
# grouped by category for the picker's top bar.
# `default` is what Stylix, the lock screen and the login screen fall back to.
pkgs:
let
  kde = name: file: "${pkgs.kdePackages.plasma-workspace-wallpapers}/share/wallpapers/${name}/contents/${file}";
  gnome = name: "${pkgs.gnome-backgrounds}/share/backgrounds/gnome/${name}";

  # swww can't decode JPEG XL, so GNOME's wallpapers are converted once at build time.
  fromJxl = name: src: pkgs.runCommandLocal "${name}.png" { } ''
    ${pkgs.imagemagick}/bin/magick ${src} $out
  '';

  stem = name:
    pkgs.lib.removeSuffix ".png"
      (pkgs.lib.removeSuffix ".jpg"
        (pkgs.lib.removeSuffix ".jpeg" name));

  groups = [
    { id = "nature"; es = "Naturaleza"; en = "Nature"; }
    { id = "places"; es = "Lugares"; en = "Places"; }
    { id = "space"; es = "Espacio"; en = "Space"; }
    { id = "abstract"; es = "Abstracto"; en = "Abstract"; }
    { id = "hollow-knight"; es = "Hollow Knight"; en = "Hollow Knight"; }
  ];

  # Ordered per category so the picker keeps a curated sequence instead of
  # alphabetical file names.
  entries = [
    # Nature
    { file = "mountain.png"; title = "Mountain"; group = "nature"; path = kde "Mountain" "images_dark/5120x2880.png"; }
    { file = "norway-arctic-sea.jpg"; title = "Arctic Sea, Norway"; group = "nature"; path = ../../assets/wallpapers/norway-arctic-sea.jpg; }
    { file = "norway-fjord.jpg"; title = "Lofoten Fjord"; group = "nature"; path = ../../assets/wallpapers/norway-fjord.jpg; }
    { file = "norway-moon.jpg"; title = "Midnight Peak, Norway"; group = "nature"; path = ../../assets/wallpapers/norway-moon.jpg; }
    { file = "norway-dusk.jpg"; title = "Lofoten Dusk"; group = "nature"; path = ../../assets/wallpapers/norway-dusk.jpg; }
    { file = "norway-aurora.jpg"; title = "Nordic Aurora"; group = "nature"; path = ../../assets/wallpapers/norway-aurora.jpg; }
    { file = "darkest-hour.jpg"; title = "Darkest Hour"; group = "nature"; path = kde "DarkestHour" "images/2560x1440.jpg"; }
    { file = "forest-path.jpg"; title = "Forest Path"; group = "nature"; path = kde "Path" "images/2560x1440.jpg"; }
    { file = "cold-ripple.jpg"; title = "Cold Ripple"; group = "nature"; path = kde "ColdRipple" "images/2560x1600.jpg"; }
    { file = "dark-peaks.jpg"; title = "Dark Peaks"; group = "nature"; path = ../../assets/wallpapers/dark-peaks.jpg; }
    { file = "glacier-lake.jpg"; title = "Glacier Lake"; group = "nature"; path = ../../assets/wallpapers/glacier-lake.jpg; }
    { file = "black-sand.jpg"; title = "Black Sand"; group = "nature"; path = ../../assets/wallpapers/black-sand.jpg; }

    # Places (Apple Park, San Francisco & landmarks)
    { file = "apple-park-ring.jpg"; title = "Apple Park Aerial"; group = "places"; path = ../../assets/wallpapers/apple-park-ring.jpg; }
    { file = "apple-park-campus.jpg"; title = "Apple Park Campus"; group = "places"; path = ../../assets/wallpapers/apple-park-campus.jpg; }
    { file = "lake.jpg"; title = "Apple Park Pond"; group = "places"; path = ../../assets/wallpapers/lake.jpg; }
    { file = "sf-golden-gate-fog.jpg"; title = "Golden Gate Fog"; group = "places"; path = ../../assets/wallpapers/sf-golden-gate-fog.jpg; }
    { file = "sf-golden-gate-sunset.jpg"; title = "Golden Gate Dusk"; group = "places"; path = ../../assets/wallpapers/sf-golden-gate-sunset.jpg; }
    { file = "sf-bay-twilight.jpg"; title = "San Francisco Bay"; group = "places"; path = ../../assets/wallpapers/sf-bay-twilight.jpg; }
    { file = "bay-bridge.jpg"; title = "Bay Bridge Night"; group = "places"; path = ../../assets/wallpapers/bay-bridge.jpg; }
    { file = "fog-castle.jpg"; title = "Eltz Castle"; group = "places"; path = ../../assets/wallpapers/fog-castle.jpg; }

    # Space
    { file = "space-saturn.jpg"; title = "Saturn"; group = "space"; path = ../../assets/wallpapers/space-saturn.jpg; }
    { file = "space-carina.jpg"; title = "Cosmic Cliffs"; group = "space"; path = ../../assets/wallpapers/space-carina.jpg; }
    { file = "space-tarantula.jpg"; title = "Tarantula Nebula"; group = "space"; path = ../../assets/wallpapers/space-tarantula.jpg; }
    { file = "space-jwst.jpg"; title = "James Webb"; group = "space"; path = ../../assets/wallpapers/space-jwst.jpg; }
    { file = "space-iss-earth.jpg"; title = "Earth from Orbit"; group = "space"; path = ../../assets/wallpapers/space-iss-earth.jpg; }
    { file = "space-galaxies.jpg"; title = "Spiral Galaxies"; group = "space"; path = ../../assets/wallpapers/space-galaxies.jpg; }

    # Abstract
    { file = "monterey-dark.jpg"; title = "Monterey Dark"; group = "abstract"; path = ../../assets/wallpapers/monterey-dark.jpg; }
    { file = "bigsur-dark.jpg"; title = "Big Sur Dark"; group = "abstract"; path = ../../assets/wallpapers/bigsur-dark.jpg; }
    { file = "ventura-dark.jpg"; title = "Ventura Dark"; group = "abstract"; path = ../../assets/wallpapers/ventura-dark.jpg; }
    { file = "glass-chip.png"; title = "Glass Chip"; group = "abstract"; path = fromJxl "glass-chip" (gnome "glass-chip-d.jxl"); }
    { file = "curvy.png"; title = "Curvy"; group = "abstract"; path = fromJxl "curvy" (gnome "curvy-d.jxl"); }
    { file = "nineish-dark-gray.png"; title = "NixOS Dark"; group = "abstract"; path = pkgs.nixos-artwork.wallpapers.nineish-dark-gray.gnomeFilePath; }

    # Hollow Knight
    { file = "hollow-knight-cliffs.jpg"; title = "Howling Cliffs"; group = "hollow-knight"; path = ../../assets/wallpapers/hollow-knight-cliffs.jpg; }
    { file = "hollow-knight-city.jpg"; title = "City of Tears"; group = "hollow-knight"; path = ../../assets/wallpapers/hollow-knight-city.jpg; }
    { file = "hollow-knight-blue-lake.jpg"; title = "Blue Lake"; group = "hollow-knight"; path = ../../assets/wallpapers/hollow-knight-blue-lake.jpg; }
    { file = "hollow-knight-tram.jpg"; title = "The Tram"; group = "hollow-knight"; path = ../../assets/wallpapers/hollow-knight-tram.jpg; }
    { file = "hollow-knight-greenpath.jpg"; title = "Greenpath"; group = "hollow-knight"; path = ../../assets/wallpapers/hollow-knight-greenpath.jpg; }
    { file = "hollow-knight-garden.jpg"; title = "Night Garden"; group = "hollow-knight"; path = ../../assets/wallpapers/hollow-knight-garden.jpg; }
    { file = "hollow-knight-nail.jpg"; title = "The Knight"; group = "hollow-knight"; path = ../../assets/wallpapers/hollow-knight-nail.jpg; }
    { file = "hollow-knight-hornet.jpg"; title = "Hornet"; group = "hollow-knight"; path = ../../assets/wallpapers/hollow-knight-hornet.jpg; }
    { file = "hollow-knight-black-egg.jpg"; title = "Black Egg Temple"; group = "hollow-knight"; path = ../../assets/wallpapers/hollow-knight-black-egg.jpg; }
    { file = "hollow-knight-cracked-vessel.jpg"; title = "Cracked Vessel"; group = "hollow-knight"; path = ../../assets/wallpapers/hollow-knight-cracked-vessel.jpg; }
    { file = "hollow-knight-kingdoms-edge.jpg"; title = "Kingdom's Edge"; group = "hollow-knight"; path = ../../assets/wallpapers/hollow-knight-kingdoms-edge.jpg; }
    { file = "hollow-knight-cast-off-shell.jpg"; title = "Cast-Off Shell"; group = "hollow-knight"; path = ../../assets/wallpapers/hollow-knight-cast-off-shell.jpg; }
    { file = "hollow-knight-citadel.jpg"; title = "Citadel Arch"; group = "hollow-knight"; path = ../../assets/wallpapers/hollow-knight-citadel.jpg; }
    { file = "hollow-knight-bell-beast.jpg"; title = "Bell Beast"; group = "hollow-knight"; path = ../../assets/wallpapers/hollow-knight-bell-beast.jpg; }
    { file = "hollow-knight-pharloom.jpg"; title = "Pharloom"; group = "hollow-knight"; path = ../../assets/wallpapers/hollow-knight-pharloom.jpg; }
  ];
in {
  default = (builtins.head entries).path;

  # Account that controls the system/general wallpaper (used by the SDDM login
  # screen and as the default for accounts that haven't picked their own yet).
  owner = "migueltaibo";

  # Symlink to the system/general wallpaper. It lives outside $HOME (which is
  # 0700) so the SDDM greeter (running as its own user) and other accounts can
  # read it. Non-owner accounts store their own choice under $XDG_STATE_HOME.
  current = "/var/lib/wallpaper/current";

  collection = pkgs.linkFarm "wallpapers"
    (map (e: { name = e.file; inherit (e) path; }) entries);

  # 640 px tall previews for the picker carousel, made once at build time so
  # it doesn't decode 5K images every time it opens and stays sharp at 1440p.
  # Named after the wallpaper minus its extension: thumbnails/mountain.jpg is
  # the preview of mountain.png.
  thumbnails = pkgs.runCommandLocal "wallpaper-thumbnails" { } ''
    mkdir $out
    ${pkgs.lib.concatStrings (map (e: ''
      ${pkgs.imagemagick}/bin/magick ${e.path} -thumbnail x640 -strip -quality 88 $out/${stem e.file}.jpg
    '') entries)}
  '';

  # Groups and ordered metadata for the Quickshell picker, so it doesn't have
  # to scan the directory or guess categories from file names.
  manifest = pkgs.writeText "wallpapers.json" (builtins.toJSON {
    inherit groups;
    items = map (e: {
      inherit (e) file title group;
      thumb = "${stem e.file}.jpg";
    }) entries;
  });
}
