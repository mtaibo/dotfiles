#!/usr/bin/env bash
# Desktop case fans (brain: projects/dotfiles/desktop-cooling.md): steps pwm2–4 from 10 % to 100 %
# and back down, a few seconds per step (longer at 100 %, so the fans reach
# their top speed), and prints the rpm each fan reaches,
# to see that they follow the PWM. Stops fan-curve while it runs and starts it
# again at the end (also on Ctrl+C). Needs root:
#
#   sudo ./scripts/fan-sweep.sh [seconds per step, default 3] [seconds at 100 %, default 10]
set -u
STEP=${1:-3}
TOP=${2:-10}
[ "$(id -u)" = 0 ] || { echo "run it with sudo" >&2; exit 1; }

H=""
for x in /sys/class/hwmon/hwmon*; do
  case "$(cat "$x/name")" in it8689 | it8689_*) H=$x ;; esac
done
[ -n "$H" ] || { echo "no it8689 sensor (it87 driver)" >&2; exit 1; }

fans="2 3 4"
restore() {
  echo
  systemctl start fan-curve && echo "fan-curve is driving the fans again"
}
trap restore EXIT
trap 'exit 130' INT TERM

systemctl stop fan-curve
for n in $fans; do echo 1 > "$H/pwm${n}_enable"; done

W=20 # bar width: one block per 100 rpm, up to 2000
bar() { # rpm -> blocks padded with spaces to W columns (printf pads bytes, and █ is 3)
  local i n=$(( $1 / 100 )) s=""
  (( n > W )) && n=$W
  for (( i = 0; i < W; i++ )); do
    if (( i < n )); then s+="█"; else s+=" "; fi
  done
  printf '%s' "$s"
}

printf '%5s' "PWM"
for n in $fans; do printf '   %5s %*s' "fan$n" $W ""; done
echo
for pct in 10 20 30 40 50 60 70 80 90 100 90 80 70 60 50 40 30 20 10; do
  for n in $fans; do echo $(( pct * 255 / 100 )) > "$H/pwm$n"; done
  if [ "$pct" = 100 ]; then sleep "$TOP"; else sleep "$STEP"; fi
  printf '%4s%%' "$pct"
  for n in $fans; do
    r=$(cat "$H/fan${n}_input")
    printf '   %5s %s' "$r" "$(bar "$r")"
  done
  echo
done
