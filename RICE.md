<div align="center">

# 🍚 The rice

**A glassy, low-colour, macOS-inspired Hyprland desktop, declared entirely in Nix.**

</div>

---

This is the tour of how my NixOS desktop looks and why. Everything here lives in this repo: nothing is clicked together by hand, so `nixos-rebuild` on a fresh machine gives back the same desktop down to the last pixel of blur. The [README](README.md) covers the machines and how the flake fits together; this file is only about the look.

## The idea

I wanted my PC to feel as calm as a Mac: dark greys, frosted glass, one accent colour and nothing shouting for attention. Most rices go for neon and rainbow; I went the other way.

- **One palette, everywhere** — [Stylix](https://github.com/nix-community/stylix) takes a single colour scheme, font set and wallpaper and themes every app it knows. Change one hex value and the bar, terminal, browser, lock screen and login screen all follow.
- **Glass, not boxes** — panels are translucent with a faint white edge, and Hyprland blurs whatever is behind them. The bar, notifications and launcher all share the same recipe.
- **Colour only when it means something** — text and chrome are grey. Blue marks the accent (git changes, a nix shell), red means something failed. Syntax highlighting is the only place the full palette shows up.
- **Declarative to the end** — every part is a Nix module. Where an app only takes a config file, the file is generated from Nix with the palette interpolated in.

## At a glance

| Part | Tool | Module |
|---|---|---|
| Theme engine | Stylix | [`modules/nixos/desktop/stylix.nix`](modules/nixos/desktop/stylix.nix) |
| Login screen | SDDM + custom QML theme | [`modules/nixos/desktop/greeter.nix`](modules/nixos/desktop/greeter.nix), [`assets/sddm/`](assets/sddm/) |
| Lock + login design | Shared Nix attrset | [`modules/lockscreen.nix`](modules/lockscreen.nix) |
| Window manager | Hyprland | [`modules/home/desktop/hyprland.nix`](modules/home/desktop/hyprland.nix) |
| Wallpapers | swww, 144 Hz Quickshell grouped carousel picker and matugen accents, on SUPER+W | [`modules/wallpapers.nix`](modules/wallpapers.nix), [`modules/home/desktop/wallpaper.nix`](modules/home/desktop/wallpaper.nix), [`assets/quickshell/wallpaper-picker/`](assets/quickshell/wallpaper-picker/) |
| Top bar | Waybar (frosted-glass pills, grouped games + tray) | [`modules/home/desktop/waybar.nix`](modules/home/desktop/waybar.nix) |
| Bar popups | eww frosted-glass cards (media, LEDs, Bluetooth, audio) | [`eww.nix`](modules/home/desktop/eww.nix), [`leds.nix`](modules/home/desktop/leds.nix), [`bluetooth.nix`](modules/home/desktop/bluetooth.nix), [`audio.nix`](modules/home/desktop/audio.nix) |
| Screen recording | `wf-recorder` + bar dot indicator, on SUPER+J | [`modules/home/desktop/screenrec.nix`](modules/home/desktop/screenrec.nix) |
| Launcher | Vicinae | [`modules/home/desktop/vicinae.nix`](modules/home/desktop/vicinae.nix) |
| Notifications | dunst | [`modules/home/desktop/dunst.nix`](modules/home/desktop/dunst.nix) |
| Lock screen | hyprlock | [`modules/home/desktop/hyprlock.nix`](modules/home/desktop/hyprlock.nix) |
| Terminal | kitty | [`modules/home/desktop/kitty.nix`](modules/home/desktop/kitty.nix) |
| Music | Cider (Apple Music), themed to match | [`modules/home/desktop/cider.nix`](modules/home/desktop/cider.nix) |
| Shortcut cheatsheet | rofi over `hyprctl binds`, on SUPER+H | [`modules/home/desktop/cheatsheet.nix`](modules/home/desktop/cheatsheet.nix) |
| Prompt | Starship | [`modules/home/starship.nix`](modules/home/starship.nix) |
| System info | fastfetch | [`modules/home/fastfetch.nix`](modules/home/fastfetch.nix) |
| Browser | Firefox + firefox-gnome-theme | [`modules/home/browsers/firefox.nix`](modules/home/browsers/firefox.nix) |

The desktop-only Home Manager modules sit in `modules/home/desktop/` and are imported only by `hosts/desktop`, because `modules/home` is shared with the Mac. Starship and fastfetch are shared by all three machines.

## From power button to desktop

```
  Power on
     │
     ▼
  systemd-boot (signed by lanzaboote, Secure Boot on)
     │
     ▼
  SDDM (weston) ──▶ glass theme          login screen, identical to the lock screen
     │
     ▼  password OK
  Hyprland
     │  exec-once: import env into systemd, start hyprland-session.target
     ▼
  hyprland-session.target ──▶ graphical-session.target
     │
     ├──▶ swww         wallpaper daemon, then the last wallpaper is restored
     ├──▶ waybar       top bar
     ├──▶ dunst        notifications (D-Bus activated)
     └──▶ vicinae      launcher daemon, so SUPER+Space opens instantly
```

Nothing is started from a long `exec-once` list. Every long-running piece is a systemd user service tied to the Hyprland session, so it starts with the session, restarts if it crashes and stops when I log out.

## 🎨 Palette, fonts and cursor

Stylix doesn't ship a scheme I liked for this, so the palette is my own base16 scheme, based on the greys macOS uses in dark mode:

| Slot | Hex | Role |
|---|---|---|
| `base00` | `#1c1c1e` | Background |
| `base01` | `#2c2c2e` | Raised surfaces |
| `base02` | `#3a3a3c` | Selection |
| `base03` | `#8e8e93` | Comments, muted text, inactive things (bright enough to read on glass) |
| `base04` | `#aeaeb2` | Secondary text |
| `base05` | `#e5e5ea` | Foreground |
| `base06` | `#f2f2f7` | Light foreground |
| `base07` | `#ffffff` | Brightest text (clock, active workspace) |
| `base08` | `#e5736b` | Red — errors, failed commands |
| `base09` | `#e0a060` | Orange |
| `base0A` | `#e5cc73` | Yellow — git rebase/merge in progress |
| `base0B` | `#7cc68a` | Green |
| `base0C` | `#7fc8d9` | Cyan |
| `base0D` | `#6aa9f2` | **Blue — the one accent** |
| `base0E` | `#c49bdc` | Purple |
| `base0F` | `#a89279` | Brown |

The accents are deliberately muted versions of Apple's system colours, so even syntax highlighting doesn't get loud.

| | Choice | Why |
|---|---|---|
| **UI font** | Inter | The closest thing to San Francisco in nixpkgs |
| **Monospace** | FiraCode Nerd Font Mono | Ligatures plus every icon the bar and prompt use |
| **Cursor** | Bibata Modern Classic, 24 px | Clean and sharp, with a macOS-like shape |
| **Opacity** | terminal 0.7 · popups 0.85 · desktop 0.6 | Enough to see the wallpaper, not so much that text suffers |

## 🧊 How the glass works

Every glass surface is built from the same layered recipe so the bar, popups, menus, notifications, launcher and wallpaper picker all feel like one material:

1. **The fill & rim** — dark neutral `base00` (`#1c1c1e`) at partial alpha with a subtle vertical top-to-bottom sheen, a `1 px` white 16 % border whose top edge brightens to 26 %, and an inner `inset 0 1px 0 rgba(255, 255, 255, 0.16)` specular highlight:
   - **Waybar pills (`999 px` radius):** `rgba(56, 56, 62, 0.56)` → `rgba(28, 28, 30, 0.48)` — light enough for Hyprland's blur and wallpaper tones to breathe through.
   - **eww popups (`22 px` radius cards):** `0.62` → `0.54` — slightly denser so multi-line device lists and sliders stay crisp over bright wallpapers.
   - **GTK bar menus & tooltips (`18 px` / `14 px`):** `0.88` → `0.84` (xdg-popups aren't layer-shell blurred), with pill items that light up in the live `@accent` on hover.
   - **Active pills everywhere** (Waybar active workspace, wallpaper picker active category, active audio/LED/menu pills): filled with the wallpaper's live matugen accent and `#161618` semibold text.
2. **The blur** — Hyprland blurs whatever is behind specific layer-shell surfaces, picked by namespace:

```nix
decoration.blur = { enabled = true; size = 5; passes = 2; brightness = 0.7; contrast = 1.0; noise = 0.02; vibrancy = 0.1; };

layerrule = [
  "blur, waybar"        "ignorealpha 0.2, waybar"
  "blur, eww-media"     "ignorealpha 0.2, eww-media"
  "blur, eww-leds"      "ignorealpha 0.2, eww-leds"
  "blur, eww-bluetooth" "ignorealpha 0.2, eww-bluetooth"
  "blur, eww-audio"     "ignorealpha 0.2, eww-audio"
  "blur, notifications" "ignorezero, notifications"
  "blur, vicinae"       "ignorealpha 0, vicinae"
];
```

`ignorealpha 0.2` (combined with keeping `box-shadow` strictly `inset` on blurred surfaces) clips Hyprland's blur tightly inside each pill and popup's exact rounded contour — with `ignorezero` or an outer drop shadow, faint shadow/anti-aliased pixels outside the corners caused a rectangular blurred halo around every pill. The blur is deliberately light (2 passes of size 5), so the shapes of the wallpaper still show through, and `brightness = 0.7` darkens whatever is behind the glass. That is what keeps grey text in a 70 % transparent terminal readable even over a bright wallpaper; a heavier, undarkened blur turned bright skies into a milky haze.

The login screen does its own blur in Qt (see below), since it runs before Hyprland exists.

## 🔑 Login screen — SDDM with a custom theme

The first thing after boot looks exactly like the lock screen: same date, clock, name, password pill and blurred wallpaper (see [hyprlock](#-lock-screen--hyprlock) below). No user list, no session picker, no buttons: just faint ‹ › arrows beside the name to switch accounts. Booting and unlocking feel like the same thing, as on a Mac.

It's SDDM running a theme I wrote in QML ([`assets/sddm/Main.qml`](assets/sddm/Main.qml)). I first tried greetd + ReGreet because Stylix themes it, but ReGreet always shows a user and a session selector. A custom SDDM theme gives full control.

### One design, two screens

The layout isn't copied between the two: it's defined once in [`modules/lockscreen.nix`](modules/lockscreen.nix) (positions, font sizes and weights, colours from Stylix, blur, texts, fade time). `hyprlock.nix` turns it into hyprlock's config, and `greeter.nix` writes the same values into a generated `Style.qml` (JSON, which is valid JavaScript) that the theme reads. Move the clock or change a colour there and both screens follow.

`Main.qml` then draws it with hyprlock's rules:

- **Positions** are offsets from the screen centre with y pointing up, and **font sizes** are points at 96 dpi (`px = pt × 4/3`), the way hyprlock renders them.
- **Background:** the wallpaper through Qt's `MultiEffect` blur, then a black layer at 30 % opacity. That layer multiplies every colour by 0.7, which is exactly what hyprlock's `brightness = 0.7` does. Vibrancy becomes a small saturation boost. The wallpaper is decoded at 480 px wide and upscaled smoothly before blurring, because a full-resolution source makes `MultiEffect` leave a blocky pattern. It's also drawn 96 px larger than the screen, so the blur's dark fringe stays off the edges.
- **Input:** the same 260 × 44 pill showing centred dots (25 % of the height, spaced at 30 % of a dot) instead of characters. The edge turns yellow while PAM checks the password, and on a wrong one it turns red and shows "Contraseña incorrecta" for 2 s.
- The cursor is hidden and everything fades in over 400 ms.

### Under the hood

- **Almost no choices to make:** every account on the machine (`migueltaibo`, `pablotaibo`, all set up the same way in `hosts/desktop/default.nix`) is passed to the theme, which starts on SDDM's last user (or the first) and switches with ←/→ or a click on the name, clearing the password. There's one session, so it always logs into Hyprland (`defaultSession = "hyprland"`). The name under the clock is the account's description, like hyprlock's `$DESC`.
- **Keyboard and cursor:** `services.xserver.xkb.layout = "es"` gives SDDM's compositor (weston) the Spanish layout, so the password types the same as in the session. The cursor is Stylix's Bibata.
- **A content hash in the theme's name** (e.g. `glass-467c1cfb`): Qt caches compiled QML by file path and modification time, and every file in the Nix store has the same 1970 mtime. Under a fixed path like `themes/glass/Main.qml`, the greeter kept running the very first compiled version after the theme changed. Hashing `Main.qml` and `Style.qml` into the name gives each version its own path, so the cache can never serve a stale one.

> Switching display managers can't be done live: use `nixos-rebuild boot` and reboot, not `switch`.

## 🪟 Window manager — Hyprland

Hyprland runs from the NixOS module (`programs.hyprland`), and its whole config is written in Nix through Home Manager's `wayland.windowManager.hyprland` (with `package = null`, so the system package is used). That's what lets Stylix reach it.

### Look

| Setting | Value |
|---|---|
| Gaps | 5 px between windows, 10 px to the screen edge |
| Borders | 2 px, active `rgba(ddddddee)` / inactive `rgba(595959aa)` |
| Corners | 10 px |
| Layout | dwindle |
| Animations | custom `snappy` bezier `0.05, 0.9, 0.1, 1.05`: windows and fades in 300 ms, workspaces in 200 ms, with a slight overshoot that feels springy |

Stylix wants to paint the active border in the blue accent. I override it with `lib.mkForce` to keep borders grey: with the accent on every focused window, blue would stop meaning anything.

### Keybindings

| Keys | Action |
|---|---|
| `SUPER` + `Space` | Launcher (Vicinae) |
| `SUPER` + `Q` | Terminal (kitty) |
| `SUPER` + `F` | Firefox (a new tab in the open window) |
| `SUPER` + `R` | Claude desktop app |
| `SUPER` + `S` | Steam |
| `SUPER` + `C` | Close window |
| `SUPER` + `Shift` + `F` | Fullscreen |
| `SUPER` + `V` | Toggle floating |
| `SUPER` + `L` | Lock screen |
| `SUPER` + `W` | Next wallpaper |
| `SUPER` + `Shift` + `W` | Pick a wallpaper (with previews) |
| `SUPER` + `H` | Shortcut cheatsheet |
| `SUPER` + `J` | Record focused screen (`wf-recorder` to `~/downloads`) |
| `SUPER` + `K` | Open Cider (also brings it back when hidden) |
| `SUPER` + `N` | Hide or show the bar |
| `SUPER` + `M` | Exit Hyprland |
| `SUPER` + arrows | Move focus |
| `SUPER` + `Shift` + arrows | Resize window |
| `SUPER` + `Alt` + arrows | Move window within the layout |
| `SUPER` + `1`…`9` | Switch workspace |
| `SUPER` + `Shift` + `1`…`9` | Send window to workspace |
| `SUPER` + drag | Left button resizes, right button moves |
| `Print` | Screenshot a region to the clipboard (`grim` + `slurp`) |
| Volume keys | `wpctl` up/down 5 %, mute |
| Media keys | `playerctl` play-pause, next, previous |

The workspace bindings are generated with a small `lib.concatMap` over `1..9` instead of 18 hand-written lines.

Every binding is a `bindd`, a bind with a description (in Spanish, without commas, since commas separate the fields; each module also gives the English one in `dotfiles.english`, and the build fails if one is missing). `SUPER + H` opens a cheatsheet built from them: a small `hypr-cheatsheet` script reads `hyprctl binds -j` from the running compositor, turns the modifier mask and key names into `SUPER + SHIFT + ←`-style labels and shows them in a centred, searchable glass rofi window, like Spotlight. Enter runs the selected shortcut. Because it reads the live binds, it can't go stale; the two mouse binds can't carry descriptions and are added by hand. Focus, resize and move use the arrows: `SUPER + h` became the cheatsheet, and `SUPER + l` used to both lock the screen and move focus right.

### Proton & game window rules

- **Hidden Wine tray & Ubisoft Connect (`special:wine-tray`):** Proton games have no system tray to dock into, so Wine opens launcher tray icons in a small untitled floating window (`class:^(steam_app_[0-9]+)$, initialTitle:^$, floating:1`). Hyprland sends it silently to `special:wine-tray` with `nofocus`. Ubisoft Connect's own windows (`title:^(Ubisoft Connect.*)$`, including `Ubisoft Connect Notification`) go to the same special workspace with `noinitialfocus` and `suppressevent activate activatefocus`, so they log in silently without stealing keyboard focus while still remaining interactive if you open `special:wine-tray` manually.
- **Unfocused rendering:** `renderunfocused` on `class:^(steam_app_[0-9]+)$` keeps Proton games rendering on hidden workspaces so switching back doesn't stall frame pacing.
- **XWayland keyboard focus (`ubisoft-quiet` in `steam.nix`):** Wine's X11 driver defaults to `UseTakeFocus=Y` (`WM_HINTS.input=False` + `WM_TAKE_FOCUS`), which Wine can drop during fullscreen `WM_STATE` transitions or while a hidden launcher still holds Wine's foreground, leaving keyboard input unresponsive in Hyprland even though the game looks focused. Wrapping Ubisoft games with `ubisoft-quiet gamemoderun %command%` sets `"UseTakeFocus"="N"` in the prefix's `user.reg` before launch (so Hyprland calls `XSetInputFocus` directly and Wine updates its foreground on `FocusIn`), checks real X11 focus with `xdotool` while the game is active as a safety net, and closes Ubisoft Connect 30 s after the game exits.

## 🖼️ Wallpapers

`SUPER + W` switches to the next wallpaper with a circle that grows out from the cursor, and `SUPER + Shift + W` opens the picker. [swww](https://github.com/LGFae/swww) draws them; a small `wallpaper` script (`next`, `prev`, `random`, `pick`, `set FILE`) drives it.

### The picker

A full-screen [Quickshell](https://quickshell.org) carousel ([`assets/quickshell/wallpaper-picker/shell.qml`](assets/quickshell/wallpaper-picker/shell.qml)): one row of rounded previews floating over a light scrim, with a floating glass category bar above it (`Nature`, `Places`, `Space`, `Abstract`, `Hollow Knight`, `All`, translated with `system-language`) and the wallpaper's title below. It opens directly in the active wallpaper's category, centred on the one in use, so themed sets stay out of the way until selected.

```
         ( Nature 12 · Places 8 · Space 6 · Abstract 6 · Hollow Knight 15 · All 47 )

                     ▫ ▫ ▪ ▪ ▮ ▮ █ █ █ ▮ ▮ ▪ ▪ ▫ ▫
                                   ▲
                             Mountain · 1 / 12
```

- **Navigation:** `←` / `→` (or `A` / `D` / `H` / `L`), wheel or touchpad scroll, or a continuous 1:1 left-button drag with momentum and snap on release; `↑` / `↓`, `Tab` / `Shift+Tab`, `1`–`9` or clicking a pill switches category; clicking a side card centres it, clicking the centred card (or double-clicking any card, `Enter` or `Space`) applies it, and `Esc`, `W`, `Q` or clicking outside closes it.
- **144 Hz rendering:** `wallpaper pick` passes a build-time JSON manifest (`modules/wallpapers.nix`), 640 px tall pre-generated thumbnails, the current wallpaper and the live matugen accent via environment variables. Cards keep a fixed GPU texture size (sharing one rounded mask) and animate solely through GPU `scale` + translation with a cached `RectangularShadow` — avoiding per-frame FBO reallocations and blur passes. `-n` keeps a second `SUPER + Shift + W` from opening another picker.

### Colours that follow the wallpaper

Every time the wallpaper changes, [matugen](https://github.com/InioX/matugen) reads it and builds a Material You palette, and the script makes every open kitty reload (`SIGUSR1`). Mostly the accent tones are used, which keeps the "one accent" idea: the accent simply becomes the wallpaper's colour.

- **Terminal:** matugen's primary, tertiary and secondary tones replace the terminal's blue, magenta and cyan (and their bright versions). The prompt uses them for git status and a nix shell, and fastfetch for its icons. Mountain turns them sky blue, the forest green, curvy lavender.
- **Bar & popups:** Waybar's pills and eww's popups keep neutral dark frosted glass while matugen's `@accent` paints the active workspace pill, connected Bluetooth, active popup controls/devices, menu hover pills and the wallpaper picker's active category and focused card border (see [Top bar](#-top-bar--waybar)).
- **Cider:** its accent colour (see [Music](#-music--cider)).
- **`ls` / `l` (eza):** eza's default theme paints most columns red, yellow and green, which would never change. `EZA_COLORS` (set in `shell.nix`, starting with `reset` to drop its per-extension colours) redraws it with only the three accent tones and greys: folders and your user in the accent, permission bits `r` / `w` / `x` in the three tones, sizes white with grey units, links, dates, dashes and the header grey. A matching minimal `LS_COLORS` replaces the one NixOS's `dircolors` sets. Red is kept only for broken links and deleted or conflicted files in git.
- **Kept fixed on purpose:** the terminal's red, green and yellow keep their meaning for other programs (errors, `git diff`, warnings), and the greys, background and foreground stay Stylix's so text stays readable on the glass.
- **Why matugen and not wallust** (which Hyprlust uses): wallust takes colours straight from the picture, and on dark wallpapers several of them came out dark grey, unreadable on a dark terminal. Material You tones have a guaranteed lightness for dark themes, so every wallpaper gives a readable accent.
- kitty loads the result with `globinclude matugen-colors.conf` after Stylix's colours; `eza` no longer uses `--color-scale=size`, whose fixed RGB greens ignored the palette.

### The collection (47 wallpapers, 5 categories)

Declared in [`modules/wallpapers.nix`](modules/wallpapers.nix) as an ordered list of `{ file, title, group, path }` entries that builds three Nix derivations: `collection` (a `linkFarm`), `thumbnails` (640 px tall JPEGs generated once at build time for 1440p sharpness) and `manifest` (`wallpapers.json`, consumed by both `wallpaper next` via `jq` and the Quickshell picker). Every image is ≥ 2560×1440 (most 3K–5K):

#### Nature (12)

| File | Title | Source | Description |
|---|---|---|---|
| `mountain.png` | Mountain | KDE Plasma (dark, 5K) | **Default.** Snowy peaks against a calm grey night sky |
| `norway-arctic-sea.jpg` | Arctic Sea, Norway | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Minimalist dark Arctic ocean, distant snow range and a single boat wake |
| `norway-fjord.jpg` | Lofoten Fjord | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Moody Norwegian fjord framed by jagged peaks under low clouds |
| `norway-moon.jpg` | Midnight Peak, Norway | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Deep cobalt moon peeking behind a snowy peak reflected in a fjord |
| `norway-dusk.jpg` | Lofoten Dusk | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Stormy Arctic peak catching warm dusk light over mirror-still water |
| `norway-aurora.jpg` | Nordic Aurora | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Subtle, calm northern lights above a dark Norwegian fjord |
| `darkest-hour.jpg` | Darkest Hour | KDE Plasma | Misty lake at blue hour |
| `forest-path.jpg` | Forest Path | KDE Plasma | A quiet path through a dark pine forest |
| `cold-ripple.jpg` | Cold Ripple | KDE Plasma | Minimalist monochrome wooden pier disappearing into lake fog |
| `dark-peaks.jpg` | Dark Peaks | [`assets/wallpapers/`](assets/wallpapers/) (3K) | Dark slate mountain ridge catching warm golden alpenglow |
| `glacier-lake.jpg` | Glacier Lake | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Twilight glacial lake with a drifting iceberg and snow-dusted peaks |
| `black-sand.jpg` | Black Sand | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Aerial monochrome shot of white surf crashing onto volcanic black sand |

#### Places (8)

| File | Title | Source | Description |
|---|---|---|---|
| `apple-park-ring.jpg` | Apple Park Aerial | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Golden-hour overhead view of the Apple Park ring and inner courtyard |
| `apple-park-campus.jpg` | Apple Park Campus | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Wide 16:9 aerial view of the Apple Park campus in Cupertino |
| `lake.jpg` | Apple Park Pond | [`assets/wallpapers/`](assets/wallpapers/) (6K) | Calm sunlit reflection across the circular Apple Park pond |
| `sf-golden-gate-fog.jpg` | Golden Gate Fog | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Golden Gate Bridge and San Francisco skyline floating above blue-hour coastal fog |
| `sf-golden-gate-sunset.jpg` | Golden Gate Dusk | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Dramatic crimson and violet twilight behind the Golden Gate Bridge |
| `sf-bay-twilight.jpg` | San Francisco Bay | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Calm twilight panorama over the San Francisco Bay and glowing coastline |
| `bay-bridge.jpg` | Bay Bridge Night | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Monochrome San Francisco Bay Bridge at night with warm light trails |
| `fog-castle.jpg` | Eltz Castle | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Medieval castle rising from misty dark-green pine hills |

#### Space (6)

| File | Title | Source | Description |
|---|---|---|---|
| `space-saturn.jpg` | Saturn | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Minimalist crescent-lit Saturn and moon suspended in pure black void |
| `space-carina.jpg` | Cosmic Cliffs | [`assets/wallpapers/`](assets/wallpapers/) (4K) | ESA/NASA James Webb Space Telescope view of the Carina Nebula |
| `space-tarantula.jpg` | Tarantula Nebula | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Deep-space JWST infrared image of the Tarantula Nebula in charcoal and gold |
| `space-jwst.jpg` | James Webb | [`assets/wallpapers/`](assets/wallpapers/) (4K) | The James Webb Space Telescope drifting against deep cosmic blue |
| `space-iss-earth.jpg` | Earth from Orbit | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Swirling atmospheric cyclone viewed from the International Space Station |
| `space-galaxies.jpg` | Spiral Galaxies | [`assets/wallpapers/`](assets/wallpapers/) (4K) | High-contrast monochrome JWST capture of interacting spiral galaxies |

#### Abstract (6)

| File | Title | Source | Description |
|---|---|---|---|
| `monterey-dark.jpg` | Monterey Dark | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Monochrome dark-grey macOS Monterey layered canyon waves |
| `bigsur-dark.jpg` | Big Sur Dark | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Minimalist dark-slate sculpted waves |
| `ventura-dark.jpg` | Ventura Dark | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Warm amber and deep indigo macOS Ventura dark bloom |
| `glass-chip.png` | Glass Chip | GNOME (JXL → PNG) | Refractive frosted glass curves on an obsidian background |
| `curvy.png` | Curvy | GNOME (JXL → PNG) | Minimal dark-grey organic curves |
| `nineish-dark-gray.png` | NixOS Dark | NixOS artwork | The NixOS snowflake on calm dark grey |

#### Hollow Knight (15)

| File | Title | Source | Description |
|---|---|---|---|
| `hollow-knight-cliffs.jpg` | Howling Cliffs | [`assets/wallpapers/`](assets/wallpapers/) (4K) | The Knight standing on windswept blue cliffs |
| `hollow-knight-city.jpg` | City of Tears | [`assets/wallpapers/`](assets/wallpapers/) (4K) | The Knight looking out over the rain-soaked blue city |
| `hollow-knight-blue-lake.jpg` | Blue Lake | [`assets/wallpapers/`](assets/wallpapers/) (1440p) | Quirrel and the Knight resting quietly beside the glowing Blue Lake |
| `hollow-knight-tram.jpg` | The Tram | [`assets/wallpapers/`](assets/wallpapers/) (4K) | The Knight and Grimmchild on the gothic Tram bench under warm lanterns |
| `hollow-knight-greenpath.jpg` | Greenpath | [`assets/wallpapers/`](assets/wallpapers/) (4K) | The Knight standing in emerald mist and falling rain |
| `hollow-knight-garden.jpg` | Night Garden | [`assets/wallpapers/`](assets/wallpapers/) (3K) | Painted night garden lit by glowing lanterns and a towering knight |
| `hollow-knight-nail.jpg` | The Knight | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Minimalist black-and-white portrait of the Knight with its nail |
| `hollow-knight-hornet.jpg` | Hornet | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Dark studio portrait of Hornet with her crimson cloak and steel needle |
| `hollow-knight-black-egg.jpg` | Black Egg Temple | [`assets/wallpapers/`](assets/wallpapers/) (4K) | The Knight confronting the chained Hollow Knight amid ember infection |
| `hollow-knight-cracked-vessel.jpg` | Cracked Vessel | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Dramatic close-up of the cracked Knight and engraved nail in amber infection |
| `hollow-knight-kingdoms-edge.jpg` | Kingdom's Edge | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Painted duel between Hornet and the Knight in falling white ash |
| `hollow-knight-cast-off-shell.jpg` | Cast-Off Shell | [`assets/wallpapers/`](assets/wallpapers/) (1440p) | Hornet beneath floating blue lanterns inside the vast Wyrm ribcage |
| `hollow-knight-citadel.jpg` | Citadel Arch | [`assets/wallpapers/`](assets/wallpapers/) (4K) | High-contrast ink silhouette of Hornet before a golden arch and teal splashes |
| `hollow-knight-bell-beast.jpg` | Bell Beast | [`assets/wallpapers/`](assets/wallpapers/) (4K) | Silksong: painted clash between Hornet and the Bell Beast among dark bells |
| `hollow-knight-pharloom.jpg` | Pharloom | [`assets/wallpapers/`](assets/wallpapers/) (1440p) | Silksong: Hornet overlooking a temple and cable car in warm painted tones |

**Per-user wallpapers, with one system default.** The system/general wallpaper lives at `/var/lib/wallpaper/current` (mode `0755`, owned by `migueltaibo`), outside `$HOME` (which is `0700`) so the `sddm` greeter and other accounts can read it. `migueltaibo` writes straight to `/var/lib/wallpaper/current`, so his choice drives his session, his hyprlock lock screen, the SDDM login screen and the initial fallback for other accounts. Every other account (`pablotaibo`) keeps its own symlink at `~/.local/state/wallpaper/current` (seeded to `/var/lib/wallpaper/current` until that user picks one) and its own matugen palette in `~/.config/`, so switching wallpapers never overwrites another account's desktop, bar, lock screen or the login screen. `systemd.tmpfiles` creates `/var/lib/wallpaper` and the first link to the default; the `L` rule never overwrites an existing link, so choices survive rebuilds. If the link ever breaks, the login screen falls back to Stylix's image.

`stylix.image` is the default wallpaper too, but Stylix's hyprpaper is turned off in favour of swww, and Hyprland's own mascot wallpaper is disabled so nothing flashes before swww draws.

## 📊 Top bar — Waybar

Adapted from [binnewbs' Hyprland rice](https://github.com/binnewbs/arch-hyprland) (JaKooLit's "window middle" layout with floating islands, workspaces in the middle, Bluetooth/audio/media popups, keyboard layout indicator and no power button) and restyled as translucent frosted-glass pills (`border-radius: 999px`, subtle vertical glass sheen around 50 % opacity over Hyprland's blur, `1 px` white rim with a brighter top specular edge, Inter 16 px with Nerd Font icons) matching the wallpaper picker's category bar. The active workspace pill takes the wallpaper's live matugen accent with dark text.

```
 (   Sábado, 5 de Diciembre 08:46 ) (  36°  󰍹 46° ) ( 󰌵 ) ( 󰐊  YouTube Video )    ( 1 2 3 4 )    ( ● ) ( [grass]   ) ( 󰂯 ) ( ES ) ( 󰋋 73% )
   clock                             temps            leds   media                   workspaces      rec   games + tray   bt    lang   audio
```

| Module | Shows | Click |
|---|---|---|
| Clock | `  Sábado, 5 de Diciembre 08:46`, always date and time, capitalised by `waybar-clock` (waybar's own clock only gives lowercase Spanish names) | Tooltip with the month's calendar |
| Temperatures | `` CPU package temp (10 s moving average from `coretemp`) and `󰍹` GPU temp (`nvidia-smi`); turns orange at 80 °C and red at 90 °C (CPU) / 83 °C (GPU) | Tooltip shows instant CPU peak plus pump and case-fan RPMs (`it87`) |
| LEDs | `󰌵` tinted in the current motherboard/case RGB colour (`󰌶` muted when off); only shown on hosts with `rgb-color` | Opens the frosted-glass LEDs popup (`leds.nix`) |
| Music / Media | Title and artist (`󰝚  Song - Artist`, ≤ 40 chars) or **`󰐊  YouTube Video`** (`󰏤  YouTube Video` when paused) when a browser plays `youtube.com` / `youtu.be` (full video title + channel stay in the tooltip and popup; `music.youtube.com` still shows track info). Built on `media-info` (`eww.nix`) rather than waybar's `mpris` module | Left: frosted-glass media popup (`eww.nix`) · middle: play / pause · right: next |
| Workspaces | Always four numbers, 1–4; the active one is a pill in live matugen `@accent` with `#161618` semibold text, occupied ones white-grey, empty ones muted grey | Switches workspace, scroll moves through them |
| Screen recording | Red dot `●` (`screenrec.nix`) shown only while `wf-recorder` is running (`SUPER + J`) | Tooltip shows stop shortcut |
| Games & Tray | `group/games`: an isometric Minecraft grass block SVG (`minecraft-grass.svg`) and background tray apps (Steam, Claude, Cider…) unified inside one glass pill with circular hover halos on every item | Minecraft opens a frosted-glass menu (**Diosesmon** launches the server instance directly, or **Prism Launcher**) via `hyprctl dispatch exec`; tray icons use each app's own menu styled with the same glass pill recipe |
| Bluetooth | `󰂯`, `󰂱` in `@accent` when connected (tooltip lists connected devices), `󰂲` muted when off (`waybar-bluetooth`) | Left: frosted-glass Bluetooth popup (`bluetooth.nix`) · right: power on/off |
| Language | `ES` or `EN`, keyboard layout and system language together (`language.nix`) | Switches both |
| Audio | Volume with its icon (`󰋋` for headphones), red when muted; no tooltip | Left: frosted-glass Audio popup (`audio.nix`) · right: mute · scroll ±5 % |

### Bar styling & glass popups

- **Pills & glass depth.** Every module is a `999 px` capsule (~42 px tall on 1440p, `padding: 10px 18px`, `Inter` 16 px weight 500 with `JetBrainsMono Nerd Font Propo` fallback for icons, tray icons 19 px). The fill uses a vertical dark-glass sheen (`0.56` → `0.48`) with a `1 px` white 16 % rim, brighter 26 % top edge and inner `inset 0 1px 0` specular highlight; outer drop shadows are omitted and Hyprland applies `ignorealpha 0.2, waybar` so the frosted blur clips strictly inside each pill's rounded contour.
- **Popups (all four eww cards + GTK bar menus).** Clicking Media, LEDs, Bluetooth or Audio opens a `380 px` wide [eww](https://github.com/elkowar/eww) frosted-glass card (`22 px` radius, vertical sheen `0.62` → `0.54`, `1 px` white rim + brighter top edge + `inset 0 1px 0`, `Inter` typography, `ignorealpha 0.2` Hyprland blur) backed by a full-screen transparent `*-closer` window so clicking anywhere outside closes it, and opening one popup closes the others:
  - **Media (`eww.nix`):** album artwork (`14 px` radius with subtle glass border), title/artist, circular transport buttons (play/pause filled in `$accent`), pill progress bar and times. Polls `media-info` (Cider's local API on port 10767 for accurate progress/art, MPRIS + `xesam:url` for everything else).
  - **LEDs (`leds.nix`):** live colour indicator + circular master power toggle, colour swatches + wallpaper-accent swatch + rainbow hue pill slider, and collapsible rounded device cards with individual power toggles and a *"Same as general"* pill button.
  - **Bluetooth (`bluetooth.nix`):** circular tinted Bluetooth badge, macOS-style pill power switch, live 120 s device scan while open, and rounded device rows (connected devices subtly framed with `$accent` state and battery).
  - **Audio (`audio.nix`):** master volume slider encapsulated inside an inner glass pill with circular mute toggle, per-application PipeWire stream mixers (hidden when nothing is playing; each app card shows its icon, cleaned name, optional media title, mute button and individual volume slider so you can turn down a game without affecting Cider/music), plus Output and Input device lists as full pills where the active device lights up in `$accent` with `#161618` semibold text (read from `pw-dump` and controlled with `wpctl`).
  - **GTK menus (`waybar.nix`):** Steam's tray menu and Minecraft's menu use a matching `18 px` dark-glass menu with hairline separators and `999 px` pill items that light up in `@accent` with `#161618` text on hover.
- **Icons & PUA safety.** Nerd Font glyphs in the Private Use Area are constructed with `builtins.fromJSON` / `jq` `\u` escapes so editors never strip them, and the Minecraft icon is an inline vector SVG (`minecraft-grass.svg`) painted via GTK CSS `background-image`.
- **Isolated from GTK & live reload.** The stylesheet starts with `* { all: unset; }`, `SUPER + N` sends `SIGUSR1` to hide/show the bar, `wallpaper` sends `SIGUSR2` to reload matugen accents, and Stylix's Waybar target stays off. Waybar and eww both run as systemd user services.

## 🔍 Launcher — Vicinae

`SUPER + Space` opens [Vicinae](https://vicinae.com), a Raycast-style launcher. Beyond apps, it searches files and emoji, keeps a clipboard history, does maths and runs commands, which makes it the closest thing to Spotlight or Raycast on Linux.

- It runs as a daemon (systemd user service), so `vicinae toggle` opens it instantly instead of cold-starting.
- Stylix generates a `stylix` theme for it and sets its window opacity to 0.85. Hyprland blurs the `vicinae` layer behind it.
- 14 px corners. It closes when it loses focus and always reopens on the root search.

## 🔔 Notifications — dunst

Notifications drop in at the top right, just under the bar, like on macOS:

- 360 px wide, up to 160 px tall, at most 5 on screen with 8 px between them, offset `(12, 52)` to clear the bar.
- The same glass as the bar: `base00` at 60 %, a 1 px white 15 % frame, 14 px corners, blurred by Hyprland's `notifications` layer rule.
- Bold title over the body in Inter, with the icon on the left (32–48 px).
- Low urgency disappears after 4 s and normal after 6 s. Critical notifications keep Stylix's red frame, sit on a more opaque background and stay until dismissed.
- Left click runs the notification's action and closes it; right click clears them all.

It's `services.dunst` in Home Manager, D-Bus activated, so there's nothing to start by hand.

## 🌐 Language — ES / EN

The bar's `ES`/`EN` island switches the keyboard and the system language together; a small `system-language` script in [`modules/home/desktop/language.nix`](modules/home/desktop/language.nix) does it:

- **Keyboard:** Hyprland's `kb_layout` becomes `us` or `es`, one layout rather than `es,us` and an index, so every keyboard follows it, including ones that appear later (Vicinae's virtual keyboard, the Bluetooth keyboard reconnecting). Hyprland runs `system-language apply` on every start and reload, since a reload brings back the config's `es`.
- **Apps:** `LANG` and `LC_TIME` are set in Hyprland, systemd and D-Bus, and Vicinae is restarted, so apps opened afterwards start in the new language. Open ones keep theirs until they are reopened.
- **My own texts:** the choice is written to `$XDG_RUNTIME_DIR/system-language`, and everything I wrote in Spanish reads it: the bar's clock and temperature tooltips, the wallpaper picker's category bar and hints, the media/LEDs/Bluetooth/audio popups, screen recording notifications, the `SUPER + H` cheatsheet (descriptions, key names, search field), the lock screen (date, "Password", "Wrong password") and fastfetch's labels.
- **Every login starts in Spanish**, since that file lives in the runtime directory. The login screen comes before any session, so it stays in Spanish.

## 🔒 Lock screen — hyprlock

`SUPER + L` locks with hyprlock. It uses Wayland's `ext-session-lock` protocol, so the compositor guarantees nothing shows or gets input while it's up, and a crash leaves the session locked, not open. It checks the password through PAM (`programs.hyprlock.enable` on the NixOS side installs its PAM service).

```
                      jueves, 23 de octubre

                          ██  ██ ██ ██
                          ██  ██ ██ ██      ← $TIME, Inter Bold 110
                          ██  ██ ██ ██

                          Miguel Taibo      ← $DESC (GECOS name)
                    ╭──────────────────────╮
                    │      Contraseña      │ ← glass pill input
                    ╰──────────────────────╯
```

- **Background:** the current wallpaper (whatever SUPER+W last picked) with 3 blur passes, darkened to 70 % brightness, plus a little vibrancy.
- **Type:** the date in Spanish at 22 pt, the clock at 110 pt bold and my name at 15 pt semibold, all in white at 87–93 % opacity.
- **Input:** a 260 × 44 pill with a translucent white 10 % fill and a 15 % outline, which I force over Stylix's solid fill. The dots and the check/fail colours (yellow while checking, red on a wrong password, with "Contraseña incorrecta" for 2 s) come from the palette.
- A 400 ms fade in and out. The cursor is hidden, and pressing Enter with an empty field does nothing.

All of these values come from [`modules/lockscreen.nix`](modules/lockscreen.nix), shared with the login screen so the two always match.

There's no hypridle on purpose: the screen never turns off or locks by itself. NixOS's `programs.hyprlock` switches hypridle on by default, so it's forced off with `lib.mkForce`.

## 🐱 Terminal — kitty

`programs.kitty` in Home Manager. Stylix sets the font (FiraCode Nerd Font Mono, 15 pt), the base16 colour table and the 0.7 background opacity, so Hyprland's blur shows through like the rest of the glass. The blue, magenta and cyan are then overridden by the wallpaper's accent (see [Colours that follow the wallpaper](#colours-that-follow-the-wallpaper)). What I set by hand is the feel (15 px padding, no window decorations, ligatures always on, no confirm-on-close) and one colour: Stylix maps bright black, the grey that eza, `ls` and the prompt's git branch use, to `base02`, almost the background, so it is overridden with `base03` (`#8e8e93`). The Mac keeps its own kitty config in `assets/kitty`.

## 🎵 Music — Cider

I use Apple Music, which has no Linux app, so [Cider](https://cider.sh) stands in: a third-party Apple Music client (Electron, the same MusicKit as music.apple.com) packaged in nixpkgs as `cider-2`, Widevine included. It's paid: it asks you to sign in to a Cider Taproom account that owns a licence before anything else, and Apple Music itself needs its subscription.

It's themed like the rest: a transparent window with Stylix's background at 70 % (so Hyprland's blur shows through, like kitty), the wallpaper's accent instead of Apple's red, no album-art tinting, Inter, and no in-app window buttons. Cider keeps its settings in `~/.config/sh.cider.genten/spa-config.yml`, so the `cider` launcher (the only one installed, with its own desktop entry) writes those keys and a small custom CSS into it with `yq` and then starts the app. matugen writes the accent to `~/.config/cider/accent` on every wallpaper change; Cider picks it up on its next start. The settings file only appears after the first launch, so the theme shows from the second one. Closing the window only hides it (`general.closeToTray`), so the music keeps playing. Its red tray icon is swapped at build time for its macOS tray template turned white (`overrideAttrs` copies it over `resources/public/tray.png`). Left click on it shows the window, right click opens Cider's menu (show / hide, quit). Launching Cider again doesn't bring a hidden window back (it boots a second copy that gives up), so when Cider is already running the `cider` launcher, and with it `SUPER + K`, "clicks" that tray icon over D-Bus instead: it finds the StatusNotifierItem whose owner process is Cider and calls `Activate`. So the tray icon has to stay on (`enableTrayIcon: true`). It runs under XWayland (`--ozone-platform=x11`): natively on Wayland its mini player shrinks the page to the artwork while the tiled window keeps its size, leaving the artwork in a corner of an empty window; through X11 the mini player fills the tile (artwork or lyrics with the controls below). It reports what's playing over MPRIS, so it shows up in the bar's player. The launcher also puts `libpulseaudio` and `libnotify` on `LD_LIBRARY_PATH`: Chromium loads them at runtime and the package doesn't ship them, so without them its audio fell back to raw ALSA (through PipeWire's ALSA plugin) and notifications were off.

## ❯ Prompt — Starship

A two-line prompt that stays out of the way:

```
 dotfiles  main ✘+                                              󱎫 3s
❯
```

**Line one, left to right:**

| Part | Style |
|---|---|
| OS icon | White. `` NixOS, `` macOS, `` Raspberry Pi OS |
| User and host | `migueltaibo@tphome` in grey, only over SSH (root shows its name in red). Without its own settings starship's `username` landed on the right in yellow |
| Directory | Bold white, the last 3 levels or from the repo root, with a `󰌾` in red if read-only |
| Git branch | Grey, with a `` prefix |
| Git state | Yellow, only during a rebase/merge/cherry-pick, with progress |
| Git status | Blue — the accent marks "you have changes" |

**Right side** (pushed over with `$fill`): the project's language and version, all in the same grey instead of a colour per language (Nerd Font symbols for ~40 languages and tools); a `nix shell` in blue; and the last command's duration if it took more than 2 s.

**Line two:** just `❯`, white when the last command succeeded and red when it failed. In vi mode it flips to `❮`.

The colours are named terminal colours (`blue`, `bright-black`, …), so they come from the terminal's palette. On the desktop that means the blue accent follows the wallpaper with kitty's; Stylix's Starship target is turned off because it would pin the names to fixed hex values. On the Mac and the Pi they come from the terminal's own theme. It's one module for all three machines.

## 💻 System info — fastfetch

Every new shell opens with an "About This Mac"-style summary:

```
             ╭─ Sistema
             │   OS          NixOS 25.11 (Xantusia)
   (NixOS    │   Kernel      6.12.87
  snowflake  │  󰏖 Paquetes    1754
   image)    │   Ventanas    Hyprland
             │   Terminal    kitty
             │   Shell       zsh
             ╰  󰅐 Encendido   3h 12m

             ╭─ Hardware
             │  󰌢 Equipo      B760M DS3H DDR4
             │   CPU         13th Gen Intel(R) Core(TM) i7-13700K
             │  󰢮 GPU         GeForce RTX 4070
             │  󰍹 Pantalla    2560x1440 @ 144 Hz
             │   Memoria     4.15 GiB / 15.38 GiB
             ╰   Disco       28.80 GiB / 195.80 GiB

             ╭─ Red
             │  󰈀 Ethernet    Conexión cableada 1
             ╰  󰩟 IP local    192.168.x.x
```

- **The logo is a real image**: the white NixOS snowflake PNG on the desktop, and a white Raspberry Pi logo on the Pi and a white Apple logo on the Mac (both rendered at build time from the Nerd Font glyphs with ImageMagick, so they match the snowflake), drawn with kitty's graphics protocol. Locally fastfetch hands kitty the file path (`kitty-direct`); over SSH that file isn't on kitty's machine, so the shell switches to the `kitty` type, which sends the pixels through the terminal. The choice lives in a `fastfetch` shell function, so typing `fastfetch` later picks the same logo as the one at login. Under tmux or in another terminal it falls back to a small text logo (`NixOS_small`, `raspbian_small` or `macos_small`).
- **Tree layout** with grey branches, blue icon + label and white values. The greys are written as the raw code `{#90}`, because fastfetch turns `bright_black` into bold + black (`1;30`), which kitty draws in the background colour. Labels are padded in Nix rather than with `key.width`, which positions by absolute column and misaligns next to a logo.
- **Red** shows the Wi-Fi network, or the wired connection when the default route goes through a cable (a small script that prints nothing otherwise, which hides the row), then the local IP of the default route. On the Mac a Tailscale row in between reads `tailscale status --json`: connected with its IPv4, or disconnected.
- The integrated Intel GPU is hidden (`hideType = "integrated"`), and uptime is formatted as `3h 12m` instead of fastfetch's English "3 hours".
- Like the prompt, it uses named terminal colours, so it follows Stylix through kitty.

## 🦊 Browser — Firefox

Firefox uses [firefox-gnome-theme](https://github.com/rafaelmardojai/firefox-gnome-theme) through Stylix's Firefox target, so it looks like a native GTK app rather than a web page in a frame: tabs and the address bar share one header, buttons and menus are rounded, and every colour comes from the palette. Stylix also sets Inter and FiraCode as the web fonts.

- The theme is versioned per Firefox release, so it's its own flake input pinned to a tag (`v150` today) that `stylix.inputs.firefox-gnome-theme` follows. When nixpkgs moves Firefox to a new major version, the tag gets bumped in `flake.nix`.
- It is pared down to one row: no home, Firefox View, account or extensions buttons, the tab strip only appears with two or more tabs, and there is no bookmarks bar (the bookmarks stay in the menu). The new tab page shows nothing at all, not even its customise (pencil) button. The minimise/maximise/close buttons the theme draws are hidden too, since they are useless on Hyprland.
- It is glass like kitty: the window is the palette background at the terminal opacity (0.7) and the toolbar, tab panel and new tab page are transparent on top, so the blurred desktop shows through; pages that paint their own background stay solid. The window's `<body>` paints an opaque grey over `:root`, so it is made transparent as well. The CSS sits in `stylix.nix` with `lib.mkAfter` so it lands after the theme's `@import` lines (CSS ignores imports that come after other rules), and `browser.tabs.allow_transparent_browser` lets the page area be see-through. Firefox marks a tiled window as fully opaque on Wayland, so Hyprland would draw nothing behind it; an `opacity 0.99 override` window rule makes it blend.
- Opening it always lands on an empty new tab: `SUPER+F` runs `firefox-tab`, which focuses the open window and sends it Ctrl+T (`firefox --new-tab` never reached the running instance), or starts Firefox on a blank page.
- The old "dark-theme" add-on is set to `blocked` in the policies, so Firefox uninstalls it from existing profiles instead of letting it paint over the theme.
- uBlock Origin is force-installed, and telemetry, Pocket and studies are off.

## ✏️ Editors and everything else

- **GTK and Qt apps** get Stylix's `adw-gtk3` theme with the palette, so file pickers, blueman and the rest match.
- **Neovim** (every shortcut is in [NVIM.md](NVIM.md)) runs [LazyVim](https://www.lazyvim.org) in kitty, set up to replace VS Code: Neo-tree explorer (single click opens), tabs, pickers, LSP, a debugger and tests, with C/C++ (clangd, CMake) and Java (jdtls, Maven, Gradle) extras on every machine (`dotfiles.nvim.ide`, on by default). On top of LazyVim's Space-leader keys it has VS Code's: Ctrl+P files, Ctrl+Shift+P command palette, Ctrl+Shift+F search, Ctrl+B explorer, Ctrl+` terminal, Ctrl+/ comment, Ctrl+Tab tabs, Alt+↑/↓ move lines, F12 / Shift+F12 definition / references, F2 rename, Ctrl+. quick fix, and F5 / F9 / F10 / F11 for debugging. Markdown stays plain; `:md` or Space c v opens a VS Code-style HTML preview (markdown-preview.nvim from nixpkgs, live and scroll-synced, with CSS in the rice's colours) in a toolbar-less Firefox profile that Hyprland tiles to the right, and Space c V a styled preview inside the terminal (render-markdown). A `.pdf` opened in Neovim shows up in Firefox's PDF viewer in that same window, and closing the buffer closes it. markdownlint is off. `:make` runs make from the nearest Makefile in a terminal that opens in the editor window like a file, explorer kept (focused, so programs can read input; q closes it; Space m too); `:help` opens my own short guide (`assets/nvim/guide.md`) and a full Vim guide (`assets/nvim/help.md`), picked with a switch in the sidebar and rendered at build time with the preview's markdown-it and CSS, in the browser; `gd` goes to a function's prototype from anywhere inside its body (or to its code from a call) and `gn` / `gN` walk through its uses; `:terminal` opens a shell the same way and `:test` runs `mvn test` (or Gradle's tests, or `make test`). C and Java files are formatted on save in one house style by `assets/nvim/code-style.py`, which runs clang-format (`assets/nvim/clang-format.yaml`, also `~/.clang-format`) and adds the custom layout: `int foo (int a)` with a space in definitions and prototypes, `(int) v` casts, single-statement ifs/loops (also `else if` after a braced branch) on one line when they fit, calls that don't fit wrapped with the first argument on the first line (a long string cut into pieces after spaces) and the rest packed below two spaces in, closing with `);` on its own line like a block (prototypes and function headers put all their parameters below the `(`), long trailing comments wrapped onto aligned `//` lines instead of splitting the code, long initializers as `= {` / elements (one line per comment, comments aligned) / `};`, one-line blocks with several statements kept while they fit, system and project includes in two groups by length, grouped defines and typedefs, structs by size after their dependencies, three blank lines around main. In Java the same rules apply, plus imports in JDK / other / static groups by length and class members in a fixed order (types, static fields, fields, constructors, methods, getters then setters under `// Getters` / `// Setters` labels, `@Override` methods, main last) and single-statement methods on one line when they fit; `:getset` or Space c G writes one-line getters and setters for the field under the cursor. Inlay hints are off in C and Java so the column-80 guide matches the code. kitty unmaps its own Ctrl+Shift+P, Ctrl+Shift+F and Ctrl+Tab (`assets/kitty/unmap.conf`) so they reach Neovim. clangd and jdtls come from Nix: Mason's clangd can't find the system headers on NixOS and Mason's jdtls is a snapshot that already needs Java 25; Mason still installs the Java debug adapter and test runner (jars) and codelldb (run through nix-ld). The colourscheme stays carbonfox (monochrome, transparent background); Stylix's Neovim target is off because it would fight LazyVim.
- **VS Code** keeps One Dark Pro. Stylix's VS Code target is off because it writes `userSettings`, which would turn `settings.json` back into a read-only symlink and break the writable-settings trick in `vscode.nix`.

## 🛠️ Changing things

| I want to… | Edit |
|---|---|
| Change the whole colour scheme | `base16Scheme` in `stylix.nix` (or point it at any scheme from `base16-schemes`) |
| Add a wallpaper | Drop it in `assets/wallpapers/` and add it to `modules/wallpapers.nix` |
| Change which terminal colours follow the wallpaper | The matugen templates in `modules/home/desktop/wallpaper.nix` |
| Change the default wallpaper | `default` in `modules/wallpapers.nix` |
| Make glass more or less see-through | `stylix.opacity` for Stylix-themed apps; the `alpha(@island, 0.75)` in `waybar.nix` and the alpha in `dunst.nix` |
| Change the blur | `decoration.blur` in `hyprland.nix` |
| Restyle the lock and login screens | `modules/lockscreen.nix` (both follow) |
| Change fonts | `stylix.fonts` |
| Add a keybinding | `bind` in `hyprland.nix` |
| Add a bar module | `modules-right` and its block in `waybar.nix`, plus a selector in its CSS |
| Fix Firefox after a major update | Bump the `firefox-gnome-theme` tag in `flake.nix` |

Then `update` (an alias for `sudo nixos-rebuild switch --flake ~/dotfiles#desktop`). Changes to the login screen or the display manager need `nixos-rebuild boot` and a reboot instead.

## Known limits

- **The login theme is hand-written QML.** It only uses stock QtQuick, Controls and Effects, but a big SDDM or Qt update could still need small tweaks to `Main.qml`.
- **Neovim and VS Code aren't on the palette**, on purpose (see above).
- **firefox-gnome-theme tracks Firefox versions.** A major Firefox update without a tag bump can leave parts of the UI slightly off until the tag catches up.
- **The fastfetch image logo is kitty-only** (directly or over SSH from kitty, not inside tmux). Everywhere else you get the small text logo.
