# The boot menu: rEFInd, styled like the rest of the rice (the blurred
# wallpaper and glass of the lock and login screens), with three entries:
#
#   NixOS            newest generation (default); Tab, F2 or Insert on it
#                    opens a submenu with the last 10 generations
#   Fortnite         the EAC boot (modules/nixos/eac.nix, `dotfiles.eac.menuEntry`)
#   Windows 11
#
# lanzaboote keeps building and signing the NixOS images (UKIs) in
# /EFI/Linux and its systemd-boot stays behind rEFInd in BootOrder, as the
# fallback if rEFInd ever fails to start. Plan and status: brain
# projects/dotfiles/fortnite-boot-plan.md.
{ config, lib, pkgs, ... }:
let
  c = config.lib.stylix.colors;
  walls = import ../../wallpapers.nix pkgs;
  # rEFInd with refind-glass.patch: no tools row, and the generations
  # submenu as a glass panel (darkened banner, rounded corners, light glass
  # selection band, white text) titled "Versiones de NixOS", without the
  # "Boot using default options" entry and with "Volver". If a nixpkgs update
  # changes rEFInd so the patch no longer applies, the build fails.
  refind = pkgs.refind.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./refind-glass.patch ];
  });
  nerdFont = "${pkgs.nerd-fonts.fira-code}/share/fonts/truetype/NerdFonts/FiraCode/FiraCodeNerdFontMono-Regular.ttf";
  # The graphics card's firmware only offers 1920x1080 here (rEFInd stayed
  # there when asked for 2560x1440, live test 2026-12-06). Below 1921 px
  # rEFInd doesn't double the icon sizes, so the cards are drawn at 192 px.
  width = 1920;
  height = 1080;

  # The look of the lock and login screens (modules/lockscreen.nix): each
  # entry is a glass card like the password field (white at 10 %, border at
  # 15 %) with a Nerd Font glyph and its name in Inter, drawn into the icon
  # (rEFInd only draws monospaced bitmap fonts, so its own label is hidden).
  # The selected card gets a brighter glass halo behind it (rEFInd's tile is
  # 1.125 x the icon: 216 for 192). Drawn 4x and scaled down for smooth edges.
  themeScript = pkgs.writeText "refind-theme.py" ''
    import sys
    from PIL import Image, ImageDraw, ImageFont

    out, nerd, inter = sys.argv[1:4]
    S = 4

    def font(path, size, var=None):
        f = ImageFont.truetype(path, size * S)
        if var:
            f.set_variation_by_name(var)
        return f

    def rounded(size, radius, fill, outline, width):
        im = Image.new("RGBA", (size * S, size * S), (0, 0, 0, 0))
        ImageDraw.Draw(im).rounded_rectangle(
            [0, 0, size * S - 1, size * S - 1], radius=radius * S,
            fill=fill, outline=outline, width=width * S)
        return im

    def card(name, glyph, title, subtitle, dim=1.0):
        im = rounded(192, 36, (255, 255, 255, 0x1a), (255, 255, 255, 0x26), 2)
        d = ImageDraw.Draw(im)
        c = S * 96
        white = lambda a: (255, 255, 255, int(a * dim))
        d.text((c, S * 78), glyph, font=font(nerd, 88), fill=white(0xee), anchor="mm")
        d.text((c, S * 147), title, font=font(inter, 20, "SemiBold"), fill=white(0xee), anchor="mm")
        if subtitle:
            d.text((c, S * 167), subtitle, font=font(inter, 13, "Regular"), fill=white(0xaa), anchor="mm")
        im.resize((192, 192), Image.LANCZOS).save(f"{out}/{name}.png")

    card("nixos", "\uf313", "NixOS", "")
    card("fortnite", "\U000f0297", "Fortnite", "")
    card("windows", "\U000f05b3", "Windows 11", "")

    # rEFInd's font for its text screens (the generations submenu): one row
    # of 96 cells, ASCII 32-126 plus "?" for anything else, cell width =
    # image width / 96. FiraCode Nerd Font Mono. Black: rEFInd inverts it
    # to white on dark backgrounds (the panel) and keeps it black on light
    # ones (its white selection bar).
    f = ImageFont.truetype(nerd, 26)
    cw = round(f.getlength("M"))
    asc, desc = f.getmetrics()
    strip = Image.new("RGBA", (cw * 96, asc + desc), (0, 0, 0, 0))
    d = ImageDraw.Draw(strip)
    for i, ch in enumerate([chr(x) for x in range(32, 127)] + ["?"]):
        d.text((i * cw, 0), ch, font=f, fill=(0, 0, 0, 255))
    strip.save(f"{out}/font.png")

    sel = rounded(216, 46, (255, 255, 255, 0x26), (255, 255, 255, 0x4d), 2)
    sel.resize((216, 216), Image.LANCZOS).save(f"{out}/selection-big.png")

  '';
  theme = pkgs.runCommandLocal "refind-theme" {
    nativeBuildInputs = [ (pkgs.python3.withPackages (p: [ p.pillow ])) ];
  } ''
    mkdir -p $out
    python3 ${themeScript} $out ${nerdFont} ${pkgs.inter}/share/fonts/truetype/InterVariable.ttf
  '';

  # Plymouth theme that only paints the screen black: from the boot menu to
  # the login screen nothing is shown (no kernel, stage 1/2 or activation
  # text). Its .plymouth file points at the store; NixOS's module rewrites
  # those paths when it copies the theme into the initrd.
  plymouthBlank = pkgs.runCommandLocal "plymouth-theme-blank" { } ''
    dir=$out/share/plymouth/themes/blank
    mkdir -p $dir
    printf '%s\n' \
      '[Plymouth Theme]' \
      'Name=Blank' \
      'Description=A black screen' \
      'ModuleName=script' \
      "" \
      '[script]' \
      "ImageDir=$dir" \
      "ScriptFile=$dir/blank.script" > $dir/blank.plymouth
    printf '%s\n' \
      'Window.SetBackgroundTopColor(0, 0, 0);' \
      'Window.SetBackgroundBottomColor(0, 0, 0);' > $dir/blank.script
  '';

  update = pkgs.writeShellApplication {
    name = "boot-menu-update";
    runtimeInputs = with pkgs; [ coreutils util-linux gnused gnugrep findutils efibootmgr sbsigntool imagemagick ];
    text = ''
      # During boot, activation runs before /boot is mounted: the
      # boot-menu service does it once it is.
      mountpoint -q /boot || exit 0
      dir=/boot/EFI/refind
      mkdir -p "$dir/theme"

      # rEFInd itself, signed with our Secure Boot key like lanzaboote's files.
      if [ -f /var/lib/sbctl/keys/db/db.key ]; then
        sbsign --key /var/lib/sbctl/keys/db/db.key --cert /var/lib/sbctl/keys/db/db.pem \
          --output "$dir/refind_x64.efi.tmp" ${refind}/share/refind/refind_x64.efi >/dev/null
        mv "$dir/refind_x64.efi.tmp" "$dir/refind_x64.efi"
      else
        cp ${refind}/share/refind/refind_x64.efi "$dir/refind_x64.efi"
      fi
      cp -f ${theme}/*.png "$dir/theme/"

      # Background: the current system wallpaper treated like the lock screen's
      # (blurred, brightness 0.7, a little more vibrant). Redone only when the wallpaper changed.
      wall=$(readlink -f /var/lib/wallpaper/current 2>/dev/null || true)
      [ -n "$wall" ] && [ -e "$wall" ] || wall=${walls.default}
      stamp="$wall $(stat -c %Y "$wall") v3"
      if [ ! -f "$dir/theme/background.png" ] || [ "$(cat "$dir/theme/background.source" 2>/dev/null)" != "$stamp" ]; then
        # rEFInd paints its text panels (the generations submenu) with the
        # banner's top-left pixel, so that corner gets a dark tone of the
        # wallpaper itself (and the white text stays readable).
        magick "$wall" -resize 640x360^ -gravity center -extent 640x360 -blur 0x6 \
          -resize ${toString width}x${toString height}! -evaluate multiply 0.7 -modulate 100,120 \
          \( +clone -resize 1x1! -evaluate multiply 0.45 \) -gravity northwest -composite -strip \
          "png24:$dir/theme/background.png.tmp"
        mv "$dir/theme/background.png.tmp" "$dir/theme/background.png"
        printf '%s' "$stamp" > "$dir/theme/background.source"
      fi

      # lanzaboote's images, newest generation first (not the eac
      # specialisation's, which eacnix deletes anyway).
      mapfile -t ukis < <(find /boot/EFI/Linux -maxdepth 1 -name 'nixos-generation-*.efi' ! -name '*specialisation*' -printf '%f\n' \
        | sort -t- -k3,3nr)
      if [ "''${#ukis[@]}" -eq 0 ]; then
        echo "boot-menu: no NixOS image in /boot/EFI/Linux; refind.conf left as it was" >&2
        exit 0
      fi

      # Notes on rEFInd 0.14.2 (from its source, 2026-12-06):
      # - without an icons directory (its own `icons` or `icons_dir`) it
      #   forces text-only mode, so icons_dir points at our theme;
      # - on screens wider than 1920 px it doubles the icon sizes after
      #   reading this file; at 1920x1080 it doesn't (see width above).
      # - `graphics on` keeps rEFInd in graphics mode when it starts an entry
      #   (otherwise it switches to text and prints a "Booting OS" header);
      #   submenu entries inherit it from their menuentry;
      # - showtools was ignored on this machine (the log kept scanning the
      #   default tools); the patch drops the tools row instead.
      entry() { # title, icon, loader, [options]
        printf 'menuentry "%s" {\n  icon /EFI/refind/theme/%s.png\n  loader %s\n  graphics on\n' "$1" "$2" "$3"
        [ -z "''${4:-}" ] || printf '  options "%s"\n' "$4"
        printf '}\n\n'
      }
      {
        printf '%s\n' \
          'timeout 5' \
          'default_selection 1' \
          'resolution ${toString width} ${toString height}' \
          'scanfor manual' \
          'hideui label,singleuser,safemode,hwtest,arrows,hints,editor,badges' \
          'use_nvram false' \
          'icons_dir theme' \
          'big_icon_size 192' \
          'banner /EFI/refind/theme/background.png' \
          'banner_scale fillscreen' \
          'selection_big /EFI/refind/theme/selection-big.png' \
          'font /EFI/refind/theme/font.png' \
          ""
        # NixOS boots the newest generation; its submenu lists the last ten,
        # dated from their system profile links (ASCII only: rEFInd's font).
        printf 'menuentry "NixOS" {\n  icon /EFI/refind/theme/nixos.png\n  loader /EFI/Linux/%s\n  graphics on\n' "''${ukis[0]}"
        for uki in "''${ukis[@]:0:10}"; do
          n=$(printf '%s' "$uki" | cut -d- -f3)
          label="Generacion $n"
          link=/nix/var/nix/profiles/system-$n-link
          [ ! -L "$link" ] || label="$label  -  $(date -d "@$(stat -c %Y "$link")" '+%d/%m/%Y %H:%M')"
          [ "$uki" != "''${ukis[0]}" ] || label="$label  (actual)"
          printf '  submenuentry "%s" {\n    loader /EFI/Linux/%s\n    graphics on\n  }\n' "$label" "$uki"
        done
        printf '}\n\n'
        [ ! -f /boot/EFI/fortnite/shell.efi ] || entry "Fortnite" fortnite /EFI/fortnite/shell.efi "-nointerrupt -nomap -noversion -delay 0"
        [ ! -f /boot/EFI/Microsoft/Boot/bootmgfw.efi ] || entry "Windows 11" windows /EFI/Microsoft/Boot/bootmgfw.efi
      } > "$dir/refind.conf.tmp"
      mv "$dir/refind.conf.tmp" "$dir/refind.conf"

      # Its firmware entry, created once (boot.nix keeps it first).
      if ! efibootmgr | grep -Eq '^Boot[0-9A-Fa-f]{4}\*? rEFInd([[:space:]]|$)'; then
        part=$(readlink -f "$(findmnt -no SOURCE /boot)")
        disk=/dev/$(lsblk -no PKNAME "$part")
        efibootmgr -q --create --disk "$disk" --part "$(cat "/sys/class/block/$(basename "$part")/partition")" \
          --label rEFInd --loader '\EFI\refind\refind_x64.efi'
      fi
    '';
  };
in {
  dotfiles.boot.firstEntry = "rEFInd";

  # Ten generations for the NixOS submenu (boot.nix keeps two). lanzaboote
  # shares identical kernels and initrds between them; each new one adds
  # ~40 MiB at most, and /boot had 857 of 1020 MiB free (2026-12-06).
  boot.lanzaboote.configurationLimit = lib.mkForce 10;

  # A silent boot after the menu: black until the login screen (boot.nix
  # already passes quiet/splash and low log levels).
  stylix.targets.plymouth.enable = false; # its theme shows a logo
  boot.plymouth = {
    enable = true;
    theme = "blank";
    themePackages = [ plymouthBlank ];
  };

  # On every switch (after lanzaboote installed the new image) and, through
  # the service, on every boot: that covers `nixos-rebuild boot` and picks up
  # the wallpaper chosen last session.
  system.activationScripts.bootMenu = lib.stringAfter
    ([ "specialfs" ] ++ lib.optional config.dotfiles.eac.menuEntry "fortniteBootEntry")
    "${update}/bin/boot-menu-update || echo 'boot-menu: update failed' >&2";

  systemd.services.boot-menu = {
    description = "Update the rEFInd boot menu";
    wantedBy = [ "multi-user.target" ];
    unitConfig.RequiresMountsFor = "/boot";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${update}/bin/boot-menu-update";
    };
  };

  environment.systemPackages = [ update ];
}
