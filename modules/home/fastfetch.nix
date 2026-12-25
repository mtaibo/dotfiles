{ config, pkgs, lib, ... }@args:
let
  inherit (pkgs.stdenv.hostPlatform) isDarwin isLinux;
  isNixOS = isLinux && (args ? osConfig);
  isPi = isLinux && !(args ? osConfig);

  key = branch: icon: label:
    "{#90}${branch}{#}  {#blue}${icon} ${label}${lib.strings.replicate (10 - builtins.stringLength label) " "}";
  mid = key "│";
  last = key "╰";
  header = title: { type = "custom"; format = "{#90}╭─{#} {#1}${title}"; };
  withTemp = "{name}{?temperature}  {#90}·{#}  {temperature}{?}";

  osIcon = if isDarwin then "" else if isNixOS then "" else "";
  kernelIcon = if isDarwin then "" else "";

  appleLogo = pkgs.runCommand "apple-logo.png" { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
    magick -background none -fill white -pointsize 1000 \
      -font ${pkgs.nerd-fonts.symbols-only}/share/fonts/truetype/NerdFonts/Symbols/SymbolsNerdFont-Regular.ttf \
      label:$'\uf179' -trim +repage -resize x568 -gravity center -extent 792x748 $out
  '';

  rpiLogo = pkgs.runCommand "raspberry-pi-logo.png" { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
    magick -background none -fill white -pointsize 480 \
      -font ${pkgs.nerd-fonts.symbols-only}/share/fonts/truetype/NerdFonts/Symbols/SymbolsNerdFont-Regular.ttf \
      label:$'' -trim -gravity center -extent 512x512 $out
  '';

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

  sessions = prefix: ''
    n=$(tmux list-sessions -F '#{session_name}' 2>/dev/null | grep -c '^${prefix}-' || true)
    if [ "$n" -gt 0 ]; then printf '\033[33m%s\033[0m' "$n"; else printf '0'; fi
  '';

  modules = lang: let t = es: en: if lang == "en" then en else es; in [
    { type = "title"; format = "{#1}{user-name}{#}{#90}@{#}{#1}{host-name}"; }
    "break"
    (header (t "Sistema" "System"))
    { type = "os"; key = mid osIcon "OS"; format = "{pretty-name}"; }
    { type = "kernel"; key = mid kernelIcon "Kernel"; format = "{release}"; }
    { type = "packages"; key = mid "󰏖" (t "Paquetes" "Packages"); format = "{all}"; }
    { type = "wm"; key = mid "" (t "Ventanas" "WM"); format = "{pretty-name}"; }
    { type = "terminal"; key = mid "" "Terminal"; format = "{pretty-name}"; }
    { type = "shell"; key = mid "" "Shell"; format = "{pretty-name}"; }
    { type = "uptime"; key = last "󰅐" (t "Encendido" "Uptime"); format = "{?days}{days}d {?}{hours}h {minutes}m"; }
    "break"
    (header "Hardware")
    { type = "host"; key = mid "󰌢" (t "Equipo" "Machine"); }
    { type = "cpu"; key = mid "" "CPU"; format = withTemp; temp = true; }
    { type = "gpu"; key = mid "󰢮" "GPU"; format = withTemp; temp = true; driverSpecific = true; hideType = "integrated"; }
    { type = "display"; key = mid "󰍹" (t "Pantalla" "Display"); format = "{width}x{height} @ {refresh-rate} Hz"; }
    { type = "memory"; key = mid "" (t "Memoria" "Memory"); format = "{used} / {total}"; }
    { type = "disk"; key = last "" (t "Disco" "Disk"); folders = "/"; format = "{size-used} / {size-total}"; }
    "break"
    (header (t "Procesos" "Processes"))
    { type = "command"; key = (if isPi then last else mid) "󰚩" "crc"; text = sessions "crc"; }
  ] ++ lib.optional (!isPi) {
    type = "command"; key = last "󰆍" "simula"; text = sessions "simula";
  } ++ [
    "break"
    (header (t "Red" "Network"))
    { type = "wifi"; key = mid "󰖩" "Wi-Fi"; format = "{?ssid}{ssid}{?}{/ssid}${t "Sin conexión" "Not connected"}{/}"; }
    { type = "command"; key = mid "󰈀" "Ethernet"; text = ethernet; }
    { type = "command"; key = mid "󰖂" "Tailscale"; text = tailscale (t "Conectado" "Connected") (t "Desconectado" "Disconnected"); }
    { type = "localip"; key = last "󰩟" (t "IP local" "Local IP"); showIpv4 = true; showIpv6 = false; showMac = false; showPrefixLen = false; defaultRouteOnly = true; format = "{ipv4}"; }
  ];
in {
  programs.fastfetch = {
    enable = true;
    settings = {
      logo = {
        type = "kitty-direct";
        source =
          if isDarwin then appleLogo
          else if isPi then rpiLogo
          else "${pkgs.nixos-icons}/share/icons/hicolor/512x512/apps/nix-snowflake-white.png";
        width = 22;
        height = 11;
        padding = { top = 3; left = 2; right = 4; };
      };
      display.separator = "  ";
      modules = modules "es";
    };
  };

  # English config is only used by NixOS workstations (modules/home/desktop/language.nix).
  xdg.configFile."fastfetch/config-en.jsonc" = lib.mkIf isNixOS {
    source = (pkgs.formats.json { }).generate "config-en.jsonc"
      (config.programs.fastfetch.settings // { modules = modules "en"; });
  };
}
