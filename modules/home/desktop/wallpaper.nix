{ config, lib, pkgs, ... }:
let
  walls = import ../../common/wallpapers.nix pkgs;
  c = config.lib.stylix.colors;
  isSystemOwner = config.home.username == walls.owner;
  # Each account keeps its own active wallpaper symlink. The system owner
  # (migueltaibo) writes straight to the shared system link so the SDDM greeter
  # and the fallback for other accounts stay in sync; other accounts keep
  # theirs under $XDG_STATE_HOME.
  userDir = "${config.xdg.stateHome}/wallpaper";
  userCurrent = if isSystemOwner then walls.current else "${userDir}/current";

  # wallpaper next|prev|random|pick|restore|set FILE
  # Draws with swww (a circle growing from the cursor), recolours the terminal,
  # bar, popups and picker from the wallpaper with matugen, and records the
  # choice in ${userCurrent}, which hyprlock reads (and SDDM too, for
  # ${walls.owner}).
  wallpaper = pkgs.writeShellApplication {
    name = "wallpaper";
    runtimeInputs = with pkgs; [ swww coreutils procps hyprland quickshell matugen jq ];
    text = ''
      dir=${walls.collection}
      thumbs=${walls.thumbnails}
      manifest=${walls.manifest}
      current=${lib.escapeShellArg userCurrent}
      system_current=${lib.escapeShellArg walls.current}
      default_wall=${lib.escapeShellArg (toString walls.default)}

      list() { jq -r --arg dir "$dir" '.items[] | "\($dir)/\(.file)"' "$manifest"; }

      # Compared by resolved path: the link may point into the collection, to
      # the system link (initial default for non-owner accounts), or straight
      # at the image. Falls back to the system wallpaper (controlled by
      # ${walls.owner}) and finally to the built-in default.
      active() {
        local f
        f=$(readlink -f "$current" 2>/dev/null || true)
        if [ -e "$f" ]; then printf '%s\n' "$f"; return; fi
        f=$(readlink -f "$system_current" 2>/dev/null || true)
        if [ -e "$f" ]; then printf '%s\n' "$f"; return; fi
        printf '%s\n' "$default_wall"
      }

      show() {
        # Grow the new wallpaper out from wherever the cursor is.
        pos=$(hyprctl cursorpos 2>/dev/null | tr -d ' ' || echo 0,0)
        swww img "$1" \
          --transition-type grow --transition-pos "$pos" --invert-y \
          --transition-duration 1.2 --transition-fps 144
      }

      # Writes the accent colours for kitty, rofi (the cheatsheet), eww, cider
      # and the bar, then makes every open kitty and waybar of this user reload
      # so they change right away.
      recolour() {
        matugen image "$1" --quiet
        pkill -u "$(id -u)" -USR1 -x .kitty-wrapped || true
        pkill -u "$(id -u)" -USR2 -x .waybar-wrapped || true
      }

      set_wallpaper() {
        show "$1"
        mkdir -p "$(dirname "$current")"
        ln -sfn "$1" "$current"
        recolour "$1"
      }

      step() {
        mapfile -t all < <(list)
        now=$(active)
        i=0
        for n in "''${!all[@]}"; do
          if [ "$(readlink -f "''${all[$n]}")" = "$now" ]; then i=$n; fi
        done
        set_wallpaper "''${all[$(( (i + $1 + ''${#all[@]}) % ''${#all[@]} ))]}"
      }

      others() {
        now=$(active)
        list | while read -r f; do
          if [ "$(readlink -f "$f")" != "$now" ]; then echo "$f"; fi
        done
      }

      pick() {
        # The carousel opens on the wallpaper in use (and its category) and runs
        # `wallpaper set` on the one chosen; -n keeps a second SUPER+Shift+W from
        # opening another.
        now=$(active)
        name=""
        while read -r f; do
          if [ "$(readlink -f "$f")" = "$now" ]; then name=$(basename "$f"); fi
        done < <(list)
        lang="es"
        if [ -r "''${XDG_RUNTIME_DIR:-}/system-language" ]; then
          lang=$(cat "$XDG_RUNTIME_DIR/system-language")
        fi
        accent="#${c.base0D}"
        if [ -r "${config.xdg.configHome}/cider/accent" ]; then
          a=$(tr -d '[:space:]' < "${config.xdg.configHome}/cider/accent")
          if [ -n "$a" ]; then accent="$a"; fi
        fi
        WALLPAPER_DIR="$dir" \
        WALLPAPER_THUMBS="$thumbs" \
        WALLPAPER_CURRENT="$name" \
        WALLPAPER_MANIFEST_JSON="$(cat "$manifest")" \
        WALLPAPER_LANG="$lang" \
        WALLPAPER_ACCENT="$accent" \
        WALLPAPER_SURFACE="#${c.base00}" \
        WALLPAPER_FONT="${config.stylix.fonts.sansSerif.name}" \
          quickshell -n -p ${../../../assets/quickshell/wallpaper-picker}
      }

      case "''${1:-next}" in
        next) step 1 ;;
        prev) step -1 ;;
        random) set_wallpaper "$(others | shuf -n 1)" ;;
        pick) pick ;;
        restore)
          # Wait for the daemon, then put back this user's last choice without
          # animation and regenerate its colours (templates may have changed).
          # Gives up after 10 s: hung here, it kept a start job queued that
          # stopped the graphical session from ending on logout.
          tries=0
          until swww query >/dev/null 2>&1; do
            tries=$((tries + 1))
            if [ "$tries" -ge 100 ]; then exit 1; fi
            sleep 0.1
          done
          f=$(active)
          if [ ! -e "$current" ]; then
            mkdir -p "$(dirname "$current")"
            if [ "$current" != "$system_current" ] && [ -e "$system_current" ]; then
              ln -sfn "$system_current" "$current"
            else
              ln -sfn "$f" "$current"
            fi
          fi
          swww img "$f" --transition-type none
          recolour "$f"
          ;;
        set) set_wallpaper "$(realpath "$2")" ;;
        *) echo "usage: wallpaper next|prev|random|pick|restore|set FILE" >&2; exit 1 ;;
      esac
    '';
  };
in {
  home.packages = [ wallpaper ];

  # Before a non-owner account picks its own wallpaper, link to the system
  # wallpaper (controlled by walls.owner) so hyprlock always has an image and
  # follows the system default until the user chooses one.
  home.activation.wallpaperDefault = lib.mkIf (!isSystemOwner) (
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      if [ ! -e ${lib.escapeShellArg userCurrent} ]; then
        run mkdir -p ${lib.escapeShellArg userDir}
        run ln -sfn ${lib.escapeShellArg walls.current} ${lib.escapeShellArg userCurrent}
      fi
    ''
  );

  services.swww.enable = true;

  # Puts the remembered wallpaper back as soon as swww starts with the session.
  systemd.user.services.wallpaper-restore = {
    Unit = {
      Description = "Restore the last wallpaper";
      After = [ "swww.service" ];
      Requires = [ "swww.service" ];
      PartOf = [ "swww.service" ];
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${wallpaper}/bin/wallpaper restore";
      TimeoutStartSec = 20;
    };
    Install.WantedBy = [ "swww.service" ];
  };

  # matugen turns the wallpaper into a Material You palette. Its accent tones
  # replace the terminal's blue, magenta and cyan (so `ls`, the prompt and
  # fastfetch take the wallpaper's colour) and give the picker its accent; the
  # bar also takes its dark surface tones for the islands. Red, green and
  # yellow keep their meaning (errors, git diff, warnings) and the terminal's
  # greys stay Stylix's so text stays readable.
  xdg.configFile = {
    "matugen/config.toml".source = (pkgs.formats.toml { }).generate "matugen.toml" {
      config = { };
      templates = {
        kitty = {
          input_path = "${config.xdg.configHome}/matugen/templates/kitty.conf";
          output_path = "${config.xdg.configHome}/kitty/matugen-colors.conf";
        };
        rofi = {
          input_path = "${config.xdg.configHome}/matugen/templates/rofi.rasi";
          output_path = "${config.xdg.configHome}/rofi/matugen-colors.rasi";
        };
        eww = {
          input_path = "${config.xdg.configHome}/matugen/templates/eww.scss";
          output_path = "${config.xdg.configHome}/eww/colors.scss";
        };
        waybar = {
          input_path = "${config.xdg.configHome}/matugen/templates/waybar.css";
          output_path = "${config.xdg.configHome}/waybar/matugen-colors.css";
        };
        cider = {
          input_path = "${config.xdg.configHome}/matugen/templates/cider-accent";
          output_path = "${config.xdg.configHome}/cider/accent";
        };
      };
    };
    "matugen/templates/kitty.conf".text = ''
      # Generated by matugen from the current wallpaper (see wallpaper.nix).
      color4  {{colors.primary.default.hex}}
      color12 {{colors.primary_fixed.default.hex}}
      color5  {{colors.tertiary.default.hex}}
      color13 {{colors.tertiary_fixed.default.hex}}
      color6  {{colors.secondary.default.hex}}
      color14 {{colors.secondary_fixed.default.hex}}
    '';
    "matugen/templates/rofi.rasi".text = ''
      * { accent: {{colors.primary.default.hex}}; }
    '';
    "matugen/templates/cider-accent".text = "{{colors.primary.default.hex}}";
    "matugen/templates/eww.scss".text = ''
      $accent: {{colors.primary.default.hex}};
      $text: {{colors.secondary.default.hex}};
      $muted: {{colors.outline.default.hex}};
    '';
    "matugen/templates/waybar.css".text = ''
      @define-color accent {{colors.primary.default.hex}};
      @define-color accent_fixed {{colors.primary_fixed.default.hex}};
      @define-color surface {{colors.surface.default.hex}};
      @define-color island {{colors.surface_container.default.hex}};
      @define-color text {{colors.secondary.default.hex}};
      @define-color muted {{colors.outline.default.hex}};
    '';
  };

  # Loaded after Stylix's colours so the wallpaper's accents win; `globinclude`
  # doesn't complain before the first wallpaper has been set.
  programs.kitty.extraConfig = lib.mkAfter "globinclude matugen-colors.conf";

  dotfiles.english = {
    "Siguiente fondo de pantalla" = "Next wallpaper";
    "Elegir fondo de pantalla" = "Choose a wallpaper";
  };

  wayland.windowManager.hyprland.settings = {
    bindd = [
      "SUPER, W, Siguiente fondo de pantalla, exec, wallpaper next"
      "SUPER SHIFT, W, Elegir fondo de pantalla, exec, wallpaper pick"
    ];
    # No Hyprland mascot/logo flashing in the moment before swww draws.
    misc = {
      disable_hyprland_logo = true;
      force_default_wallpaper = 0;
    };
  };

  # swww replaces the hyprpaper Stylix would otherwise run, and the lock screen
  # follows this user's wallpaper instead of Stylix's fixed image.
  stylix.targets.hyprland.hyprpaper.enable = false;
  stylix.targets.hyprlock.useWallpaper = false;
  programs.hyprlock.settings.background.path = userCurrent;
}
