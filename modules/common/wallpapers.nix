# The wallpapers SUPER+W cycles through (modules/home/desktop/wallpaper.nix).
# Plasma's Mountain from nixpkgs, plus my own picks in assets/wallpapers/,
# grouped by category for the picker's top bar. Entries with a credit above come
# from Wikimedia Commons, cropped to 16:9 and resized to 5K (4K when the original
# is smaller or softer).
# `default` is what Stylix, the lock screen and the login screen fall back to.
pkgs:
let
  kde = name: file: "${pkgs.kdePackages.plasma-workspace-wallpapers}/share/wallpapers/${name}/contents/${file}";

  stem = name:
    pkgs.lib.removeSuffix ".png"
      (pkgs.lib.removeSuffix ".jpg"
        (pkgs.lib.removeSuffix ".jpeg" name));

  groups = [
    { id = "nature"; es = "Naturaleza"; en = "Nature"; }
    { id = "places"; es = "Lugares"; en = "Places"; }
    { id = "space"; es = "Espacio"; en = "Space"; }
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
    { file = "glacier-lake.jpg"; title = "Glacier Lake"; group = "nature"; path = ../../assets/wallpapers/glacier-lake.jpg; }
    { file = "black-sand.jpg"; title = "Black Sand"; group = "nature"; path = ../../assets/wallpapers/black-sand.jpg; }
    # Wolfgang Moroder, CC BY-SA 3.0: File:Odles da Seceda da duman tl nibl Gherdëina.jpg
    { file = "seceda.jpg"; title = "Seceda, Dolomites"; group = "nature"; path = ../../assets/wallpapers/seceda.jpg; }
    # Wolfgang Moroder, CC BY-SA 3.0: File:Drei Zinnen Tre Cime di Lavaredo Dolomites.jpg
    { file = "tre-cime.jpg"; title = "Tre Cime, Dolomites"; group = "nature"; path = ../../assets/wallpapers/tre-cime.jpg; }
    # Nir B. Gurung, CC BY-SA 4.0: File:Sunset view of Everest.jpg
    { file = "everest.jpg"; title = "Everest at Sunset"; group = "nature"; path = ../../assets/wallpapers/everest.jpg; }
    # Nicola Beltraminelli, CC BY-SA 3.0: File:Aux aurores sur la Cresta Signal.jpg
    { file = "cresta-signal.jpg"; title = "Cresta Signal, Alps"; group = "nature"; path = ../../assets/wallpapers/cresta-signal.jpg; }
    # Pedro Szekely, CC BY-SA 2.0: File:Cuernos del Paine in Torres del Paine National Park.jpg
    { file = "torres-del-paine.jpg"; title = "Torres del Paine"; group = "nature"; path = ../../assets/wallpapers/torres-del-paine.jpg; }
    # Frank Schulenburg, CC BY-SA 4.0: File:North face of Mount Shasta at sunset-2175.jpg
    { file = "mount-shasta.jpg"; title = "Mount Shasta"; group = "nature"; path = ../../assets/wallpapers/mount-shasta.jpg; }
    # Jakub Fryš, CC BY-SA 4.0: File:Lake in Dome Creek.jpg
    { file = "dome-creek.jpg"; title = "Dome Creek, Canada"; group = "nature"; path = ../../assets/wallpapers/dome-creek.jpg; }
    # Neuropape, CC BY-SA 4.0: File:Cappella del lago di Braies.jpg
    { file = "lago-di-braies.jpg"; title = "Lago di Braies"; group = "nature"; path = ../../assets/wallpapers/lago-di-braies.jpg; }
    # Johannes Groll, CC0: File:Lofoten, Norway (Unsplash).jpg
    { file = "lofoten-aurora.jpg"; title = "Lofoten Aurora"; group = "nature"; path = ../../assets/wallpapers/lofoten-aurora.jpg; }
    # Sergey Pesterev, CC BY-SA 4.0: File:Ogoy island in winter.jpg
    { file = "baikal-ice.jpg"; title = "Baikal Ice"; group = "nature"; path = ../../assets/wallpapers/baikal-ice.jpg; }
    # Donatas Dabravolskas, CC BY-SA 4.0: File:Sweet Bread Mountain.jpg
    { file = "praia-vermelha.jpg"; title = "Praia Vermelha, Rio"; group = "nature"; path = ../../assets/wallpapers/praia-vermelha.jpg; }
    # Jar.ciurus, CC BY 3.0: File:Plaza Pustkowo 1.jpg
    { file = "baltic-coast.jpg"; title = "Baltic Coast"; group = "nature"; path = ../../assets/wallpapers/baltic-coast.jpg; }

    # Places (Apple Park, San Francisco & landmarks)
    { file = "apple-park-ring.jpg"; title = "Apple Park Aerial"; group = "places"; path = ../../assets/wallpapers/apple-park-ring.jpg; }
    { file = "apple-park-campus.jpg"; title = "Apple Park Campus"; group = "places"; path = ../../assets/wallpapers/apple-park-campus.jpg; }
    { file = "lake.jpg"; title = "Apple Park Pond"; group = "places"; path = ../../assets/wallpapers/lake.jpg; }
    { file = "sf-golden-gate-fog.jpg"; title = "Golden Gate Fog"; group = "places"; path = ../../assets/wallpapers/sf-golden-gate-fog.jpg; }
    { file = "sf-golden-gate-sunset.jpg"; title = "Golden Gate Dusk"; group = "places"; path = ../../assets/wallpapers/sf-golden-gate-sunset.jpg; }
    { file = "sf-bay-twilight.jpg"; title = "San Francisco Bay"; group = "places"; path = ../../assets/wallpapers/sf-bay-twilight.jpg; }
    { file = "fog-castle.jpg"; title = "Eltz Castle"; group = "places"; path = ../../assets/wallpapers/fog-castle.jpg; }
    # Superbass, CC BY-SA 4.0: File:2024-11-17-Lower Manhattan-0593.jpg
    { file = "manhattan-dusk.jpg"; title = "Manhattan Dusk"; group = "places"; path = ../../assets/wallpapers/manhattan-dusk.jpg; }
    # Giles Laurent, CC BY-SA 4.0: File:001 Chateau de Chillon and Dents du Midi Photo by Giles Laurent.jpg
    { file = "chillon-castle.jpg"; title = "Chillon Castle"; group = "places"; path = ../../assets/wallpapers/chillon-castle.jpg; }
    # Ansgar Koreng, CC BY-SA 4.0: File:Rubjerg Knude Fyr, Hjørring, Denmark, 1807072231, ako.jpg
    { file = "rubjerg-knude.jpg"; title = "Rubjerg Knude Lighthouse"; group = "places"; path = ../../assets/wallpapers/rubjerg-knude.jpg; }
    # King of Hearts, CC BY-SA 4.0: File:Forrest Gump Point Monument Valley November 2018 001.jpg
    { file = "monument-valley.jpg"; title = "Monument Valley"; group = "places"; path = ../../assets/wallpapers/monument-valley.jpg; }

    # Space
    { file = "space-saturn.jpg"; title = "Saturn"; group = "space"; path = ../../assets/wallpapers/space-saturn.jpg; }
    # NASA, Public domain: File:Earthset (art002e009288).jpg
    { file = "space-earthset.jpg"; title = "Earthset, Artemis II"; group = "space"; path = ../../assets/wallpapers/space-earthset.jpg; }
    # NASA, Public domain: File:The Edge of Two Worlds (art002e009285).jpg
    { file = "space-moon-earth.jpg"; title = "Moon and Earth, Artemis II"; group = "space"; path = ../../assets/wallpapers/space-moon-earth.jpg; }
    # Lviatour, CC BY-SA 4.0: File:Eclipse-totale-2026-couronne-Luc-Viatour.jpg
    { file = "space-eclipse.jpg"; title = "Total Eclipse 2026"; group = "space"; path = ../../assets/wallpapers/space-eclipse.jpg; }
    # NASA's Scientific Visualization Studio, Public domain: File:The Rich Color Variations of Pluto (SVS30695).tiff
    { file = "space-pluto.jpg"; title = "Pluto"; group = "space"; path = ../../assets/wallpapers/space-pluto.jpg; }
    # NASA/JPL-Caltech/SwRI/MSSS, Public domain: File:Jovian Tempest.tif
    { file = "space-jupiter.jpg"; title = "Jovian Tempest"; group = "space"; path = ../../assets/wallpapers/space-jupiter.jpg; }
    # NASA/ESA and the Hubble Heritage Team, Public domain: File:M104 ngc4594 sombrero galaxy hi-res.jpg
    { file = "space-sombrero.jpg"; title = "Sombrero Galaxy"; group = "space"; path = ../../assets/wallpapers/space-sombrero.jpg; }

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
