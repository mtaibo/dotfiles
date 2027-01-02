# The line icons of the bar and its popups: TPCloud's (web/ui/Icon.vue) plus
# the ones it lacks, in the same weight. They become a font, so they take the
# colour and size of the text, and SVG files for the tray.
# To add one: draw it in assets/icons/line.json on a 24 grid, about 17 units
# tall so they all look the same size, and with no frame around it.
{ lib, pkgs, ... }:
let
  file = ../../../assets/icons/line.json;
  # Named after its content: with one name, a program still holding the last
  # version would draw some icons as others.
  family = "Line Icons ${lib.substring 0 8 (builtins.hashFile "sha256" file)}";
  paths = lib.importJSON file;

  # Plane 16's private use area, which no Nerd Font touches: U+100000 is the
  # surrogate pair dbc0 dc00, and each icon takes the next one in name order
  # (build-font.py does the same).
  glyph = i: builtins.fromJSON ''"\udbc0\u${lib.toLower (lib.toHexString (56320 + i))}"'';

  font = pkgs.runCommand "line-icons-font" {
    nativeBuildInputs = [ (pkgs.python3.withPackages (p: [ p.fonttools p.picosvg p.skia-pathops ])) ];
  } ''
    mkdir -p $out/share/fonts/opentype
    python3 ${../../../assets/icons/build-font.py} ${file} "${family}" 100000 \
      $out/share/fonts/opentype/line-icons.otf
  '';
in {
  options.dotfiles.icons = lib.mkOption {
    type = lib.types.attrs;
    readOnly = true;
    description = "The line icons: `glyph.<name>` as text, `svg <name>` as a file, and the font's `family`.";
  };

  config = {
    home.packages = [ font ];
    dotfiles.icons = {
      inherit family font;
      glyph = lib.listToAttrs (lib.imap0 (i: name: lib.nameValuePair name (glyph i)) (lib.attrNames paths));
      svg = name: pkgs.writeText "${name}.svg" ''
        <svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#f2f2f5" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">${
          lib.replaceStrings [ "currentColor" ] [ "#f2f2f5" ] paths.${name}
        }</svg>
      '';
    };
  };
}
