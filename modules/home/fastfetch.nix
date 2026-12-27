{ config, pkgs, lib, ... }@args:
let
  inherit (pkgs.stdenv.hostPlatform) isDarwin isLinux;
  isNixOS = isLinux && (args ? osConfig);

  # Accent icon and grey label; labels are padded here because key.width
  # positions by absolute column and misaligns next to the logo. The greys
  # are raw codes: fastfetch turns `bright_black` into bold + black.
  key = icon: label:
    "{#34}${icon}{#}  {#90}${label}${lib.strings.replicate (11 - builtins.stringLength label) " "}{#}";
  # Nerd Font glyphs of the Private Use Area, escaped so editors never strip them.
  glyph = code: builtins.fromJSON "\"\\u${code}\"";
  dot = "  {#90}·{#}  ";
  withTemp = name: "${name}{?temperature}${dot}{temperature}{?}";
  # Both PCs report "NNth Gen Intel(R) Core(TM) i7-…": keep only the model.
  cpuName = if isNixOS then "Intel Core {name~27}" else "{name}";
  withBar = bar: used: total: "{${bar}}  {${used}} {#90}/ {${total}}{#}";

  osIcon = if isDarwin then "" else if isNixOS then "" else "";
  kernelIcon = if isDarwin then "" else "";

  # Drawn only with half and quadrant blocks, which phone fonts have too. Fixed
  # brand colours, because a terminal theme's own can turn them into anything.
  logo =
    if isDarwin then { source = ../../assets/fastfetch/apple.txt; color."1" = "#e5e5ea"; }
    else if isNixOS then { source = ../../assets/fastfetch/nixos.txt; color = { "1" = "#5277c3"; "2" = "#7ebae4"; }; }
    else { source = ../../assets/fastfetch/raspberry.txt; color = { "1" = "#6cc04a"; "2" = "#d6335c"; }; };

  ethernet = if isDarwin then ''
    i=$(route -n get default 2>/dev/null | awk '/interface:/ { print $2 }')
    p=$(networksetup -listallhardwareports | awk -v d="Device: $i" '/^Hardware Port: / { sub(/^Hardware Port: /, ""); p = $0 } $0 == d { print p }')
    case "$p" in ""|Wi-Fi) ;; *) printf '%s' "$p" ;; esac
  '' else ''
    i=$(${pkgs.iproute2}/bin/ip route show default 2>/dev/null | awk '{ print $5; exit }')
    case "$i" in en*|eth*) ;; *) exit 0 ;; esac
    [ -d "/sys/class/net/$i/wireless" ] && exit 0
    n=$(nmcli -g GENERAL.CONNECTION device show "$i" 2>/dev/null || true)
    printf '%s' "''${n:-$i}"
  '';

  # Prints Tailscale state + IPv4 only when tailscale is installed on this host.
  tailscale = on: off: ''
    ts=$(command -v tailscale 2>/dev/null || [ -x /Applications/Tailscale.app/Contents/MacOS/Tailscale ] && echo /Applications/Tailscale.app/Contents/MacOS/Tailscale || true)
    [ -n "$ts" ] || exit 0
    "$ts" status --json 2>/dev/null | ${pkgs.jq}/bin/jq -r 'if .BackendState == "Running"
      then "${on}  \u001b[90m·\u001b[0m  " + ([.Self.TailscaleIPs[] | select(contains(":") | not)][0] // "")
      else "${off}" end'
  '';

  # Background tmux sessions; prints nothing (which hides the row) without any.
  sessions = ''
    count() { tmux list-sessions -F '#{session_name}' 2>/dev/null | grep -c "^$1-" || true; }
    out=""
    for s in crc simula; do
      n=$(count "$s")
      [ "''${n:-0}" -gt 0 ] && out="$out''${out:+  \033[90m·\033[0m  }$s \033[33m$n\033[0m"
    done
    printf '%b' "$out"
  '';

  modules = lang: let t = es: en: if lang == "en" then en else es; in [
    { type = "title"; format = "{#1;34}{user-name}{#}{#90} @ {#}{#1}{host-name}{#}"; }
    "break"
    { type = "os"; key = key osIcon (t "Sistema" "System"); format = "{pretty-name}"; }
    { type = "kernel"; key = key kernelIcon "Kernel"; format = "{release}"; }
    { type = "wm"; key = key (glyph "f2d2") (t "Ventanas" "WM"); format = "{pretty-name}"; }
    { type = "shell"; key = key (glyph "f489") "Shell"; format = "{pretty-name}"; }
    { type = "packages"; key = key "󰏖" (t "Paquetes" "Packages"); format = "{all}"; }
    { type = "uptime"; key = key "󰅐" (t "Encendido" "Uptime"); format = "{?days}{days} d {?}{hours} h {minutes} min"; }
    "break"
    { type = "cpu"; key = key (glyph "f4bc") "CPU"; format = withTemp cpuName; temp = true; }
    { type = "gpu"; key = key "󰢮" "GPU"; format = withTemp "{name}"; temp = true; driverSpecific = true; hideType = "integrated"; }
    { type = "display"; key = key "󰍹" (t "Pantalla" "Display"); format = "{width} × {height}${dot}{refresh-rate} Hz"; }
    { type = "memory"; key = key (glyph "efc5") (t "Memoria" "Memory"); format = withBar "percentage-bar" "used" "total"; }
    { type = "disk"; key = key "󰋊" (t "Disco" "Disk"); folders = "/"; format = withBar "size-percentage-bar" "size-used" "size-total"; }
    "break"
    { type = "wifi"; key = key "󰖩" "Wi-Fi"; format = "{?ssid}{ssid}{?}{/ssid}${t "Sin conexión" "Not connected"}{/}"; }
    { type = "command"; key = key "󰈀" "Ethernet"; text = ethernet; }
    { type = "localip"; key = key "󰩟" (t "IP local" "Local IP"); showIpv4 = true; showIpv6 = false; showMac = false; showPrefixLen = false; defaultRouteOnly = true; format = "{ipv4}"; }
    { type = "command"; key = key "󰖂" "Tailscale"; text = tailscale (t "Conectado" "Connected") (t "Desconectado" "Disconnected"); }
    { type = "command"; key = key "󰆍" (t "Sesiones" "Sessions"); text = sessions; }
  ];

  # Small or tall-and-narrow terminals: only the essentials, in under 40 columns.
  compactModules = lang: let t = es: en: if lang == "en" then en else es; in [
    { type = "title"; format = "{#1;34}{user-name}{#}{#90} @ {#}{#1}{host-name}{#}"; }
    "break"
    { type = "os"; key = key osIcon (t "Sistema" "System"); format = "{name} {version-id}"; }
    { type = "uptime"; key = key "󰅐" (t "Encendido" "Uptime"); format = "{?days}{days} d {?}{hours} h {minutes} min"; }
    { type = "cpu"; key = key (glyph "f4bc") "CPU"; format = cpuName; }
    { type = "gpu"; key = key "󰢮" "GPU"; format = "{name}"; hideType = "integrated"; }
    { type = "memory"; key = key (glyph "efc5") (t "Memoria" "Memory"); format = "{used} {#90}/ {total}{#}"; }
    { type = "disk"; key = key "󰋊" (t "Disco" "Disk"); folders = "/"; format = "{size-used} {#90}/ {size-total}{#}"; }
    { type = "localip"; key = key "󰩟" (t "IP local" "Local IP"); showIpv4 = true; showIpv6 = false; showMac = false; showPrefixLen = false; defaultRouteOnly = true; format = "{ipv4}"; }
  ];

  settings = config.programs.fastfetch.settings;
  # Logo on top; the shell moves it to the left when the
  # terminal is wide but short.
  compact = lang: settings // {
    logo = settings.logo // {
      position = "top";
      padding = { top = 1; left = 0; right = 1; };
    };
    modules = compactModules lang;
  };
  json = name: (pkgs.formats.json { }).generate "${name}.jsonc";
in {
  programs.fastfetch = {
    enable = true;
    settings = {
      logo = {
        type = "file";
        source = "${logo.source}";
        inherit (logo) color;
        padding = { top = 4; left = 2; right = 5; };
      };
      display = {
        separator = "";
        size.ndigits = 1;
        percent.type = [ "num" "bar" ];
        bar = {
          width = 14;
          char = { elapsed = "━"; total = "━"; };
          border = { left = ""; right = ""; };
          color = { elapsed = "34"; total = "2;90"; };
        };
      };
      modules = modules "es";
    };
  };

  # The `fastfetch` shell function (shell.nix) picks one by terminal size and
  # language; English is only used by NixOS workstations (desktop/language.nix).
  xdg.configFile = {
    "fastfetch/compact.jsonc".source = json "compact" (compact "es");
  } // lib.optionalAttrs isNixOS {
    "fastfetch/config-en.jsonc".source = json "config-en" (settings // { modules = modules "en"; });
    "fastfetch/compact-en.jsonc".source = json "compact-en" (compact "en");
  };
}
