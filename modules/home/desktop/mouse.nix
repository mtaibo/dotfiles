{ pkgs, ... }:
let
  # `mouse`: a small terminal UI for the pointer's sensitivity and
  # acceleration. The values live in each user's own ~/.local/state, so every
  # account keeps its own (the Home Manager setup is the same for all of them).
  # `mouse apply` re-applies them when Hyprland starts or reloads its config.
  mouse = pkgs.writeShellApplication {
    name = "mouse";
    runtimeInputs = with pkgs; [ hyprland coreutils gawk ncurses ];
    text = ''
      state="''${XDG_STATE_HOME:-$HOME/.local/state}/mouse"
      file="$state/settings"
      sens=0
      flat=0
      # shellcheck disable=SC1090
      [ -f "$file" ] && . "$file"

      # clamp VALUE [DELTA]: VALUE + DELTA kept within -1..1.
      clamp() { awk -v v="$1" -v d="''${2:-0}" 'BEGIN { v += d; if (v < -1) v = -1; if (v > 1) v = 1; printf "%.2f", v }'; }
      apply() {
        hyprctl --batch "keyword input:sensitivity $sens; keyword input:accel_profile $([ "$flat" = 1 ] && echo flat || echo adaptive)" >/dev/null
      }
      save() {
        mkdir -p "$state"
        printf 'sens=%s\nflat=%s\n' "$sens" "$flat" >"$file"
      }

      case "''${1:-}" in
        apply) [ -f "$file" ] && apply; exit 0 ;;
        reset) exec /run/wrappers/bin/sudo -n /run/current-system/sw/bin/mouse-reset ;;
        get) echo "sensibilidad $sens, aceleración $([ "$flat" = 1 ] && echo plana || echo adaptativa)"; exit 0 ;;
        -h|--help)
          echo "mouse            interfaz para ajustar el ratón"
          echo "mouse <-1..1>    fija la sensibilidad"
          echo "mouse get        muestra los valores de este usuario"
          echo "mouse reset      reinicia el receptor USB si el ratón deja de ir"
          exit 0 ;;
        "") ;;
        *)
          if [[ "$1" =~ ^-?[0-9]*\.?[0-9]+$ ]]; then
            sens=$(clamp "$1"); apply; save; echo "sensibilidad $sens"; exit 0
          fi
          echo "mouse: valor no válido: $1 (usa -1..1)" >&2; exit 1 ;;
      esac

      # Interactive: changes apply live; Enter keeps them, Esc undoes them.
      orig_sens=$sens orig_flat=$flat
      tput civis; stty -echo
      trap 'tput cnorm; stty echo' EXIT

      draw() {
        local width=41 pos i bar=""
        pos=$(awk -v s="$sens" -v w="$width" 'BEGIN { printf "%d", (s + 1) / 2 * (w - 1) + 0.5 }')
        for ((i = 0; i < width; i++)); do
          if ((i == pos)); then bar+="●"; elif ((i == width / 2)); then bar+="┼"; else bar+="─"; fi
        done
        printf '\033[H\033[J'
        printf '\n  \033[1mRatón\033[0m  ·  %s\n\n' "$USER"
        printf '  Sensibilidad  \033[1m%5s\033[0m\n' "$sens"
        printf '  lento %s rápido\n\n' "$bar"
        printf '  Aceleración   \033[1m%s\033[0m\n\n' "$([ "$flat" = 1 ] && echo "plana (sin aceleración)" || echo "adaptativa")"
        printf '  \033[2m←/→ ±0.05   ↑/↓ ±0.20   a aceleración   0 por defecto\n'
        printf '  Enter guardar   Esc/q cancelar\033[0m\n'
      }

      while true; do
        draw
        IFS= read -rsn1 key
        if [ "$key" = $'\e' ]; then
          read -rsn2 -t 0.01 rest || true
          key+="$rest"
        fi
        case "$key" in
          $'\e[C'|$'\eOC'|l) sens=$(clamp "$sens" 0.05) ;;
          $'\e[D'|$'\eOD'|h) sens=$(clamp "$sens" -0.05) ;;
          $'\e[A'|$'\eOA'|k) sens=$(clamp "$sens" 0.2) ;;
          $'\e[B'|$'\eOB'|j) sens=$(clamp "$sens" -0.2) ;;
          a|A) flat=$((1 - flat)) ;;
          0) sens=0; flat=0 ;;
          "") save; printf '\033[H\033[J  Guardado para %s.\n' "$USER"; exit 0 ;;
          $'\e'|q|Q) sens=$orig_sens flat=$orig_flat; apply; printf '\033[H\033[J'; exit 0 ;;
          *) continue ;;
        esac
        sens=$(clamp "$sens")
        apply
      done
    '';
  };
in {
  home.packages = [ mouse ];
  # `exec` (not exec-once) also runs on a config reload, which resets input.
  wayland.windowManager.hyprland.settings.exec = [ "mouse apply" ];
}
