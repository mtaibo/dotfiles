#!/usr/bin/env bash
# Desktop cooling test (brain: projects/dotfiles/desktop-cooling.md): tells a bad CPU-to-cold-plate
# contact (paste, mounting) apart from a weak liquid loop (pump, radiator).
#
#   1. One busy thread for 20 s on five P-cores in turn: per-core hotspots.
#   2. Two busy threads for 180 s: does the temperature creep up (the liquid
#      heating) or stay flat?
#   3. 60 s of recovery: how fast it falls back to idle.
#
# Needs the it87 driver (motherboard.nix) for the pump and fan speeds. Takes
# about 7 minutes; no root needed. Run it with nothing else busy.
set -u
H="" C=""
for x in /sys/class/hwmon/hwmon*; do
  case "$(cat "$x/name")" in
    it8689 | it8689_*) H=$x ;;
    coretemp) C=$x ;;
  esac
done
[ -n "$C" ] || { echo "no coretemp sensor" >&2; exit 1; }

core_temp() { # coretemp "Core N" -> °C
  for l in "$C"/temp*_label; do
    if [ "$(cat "$l")" = "Core $1" ]; then echo $(( $(cat "${l%_label}_input") / 1000 )); return; fi
  done
}
pkg() { echo $(( $(cat "$C/temp1_input") / 1000 )); }
pcore_spread() { # coldest-hottest P-core
  local mn=200 mx=0 t id
  for cpu in 0 2 4 6 8 10 12 14; do
    id=$(cat /sys/devices/system/cpu/cpu$cpu/topology/core_id)
    t=$(core_temp "$id")
    [ "$t" -lt "$mn" ] && mn=$t
    [ "$t" -gt "$mx" ] && mx=$t
  done
  echo "$mn-$mx"
}
fans() {
  [ -n "$H" ] || { echo "(no it87)"; return; }
  echo "pump $(cat "$H/fan1_input") fans $(cat "$H/fan2_input")/$(cat "$H/fan3_input")/$(cat "$H/fan4_input") pwm $(( $(cat "$H/pwm2") * 100 / 255 ))%"
}
freq() { echo $(( $(cat /sys/devices/system/cpu/cpu$1/cpufreq/scaling_cur_freq) / 1000 )); }
burn() { taskset -c "$1" timeout "$2" sh -c 'while :; do :; done' & }

echo "== idle: pkg $(pkg)°C  P-cores $(pcore_spread)°C  $(fans)"

echo "== phase 1: one thread, 20 s on each P-core"
for cpu in 0 4 8 12 14; do
  id=$(cat /sys/devices/system/cpu/cpu$cpu/topology/core_id)
  burn "$cpu" 20; pid=$!
  max=0; maxp=0; f=0
  for i in $(seq 20); do
    sleep 1
    t=$(core_temp "$id"); p=$(pkg)
    [ "$t" -gt "$max" ] && max=$t
    [ "$p" -gt "$maxp" ] && maxp=$p
    [ "$i" -eq 10 ] && f=$(freq "$cpu")
  done
  wait "$pid" 2>/dev/null
  echo "cpu$cpu (Core $id): core max ${max}°C  pkg max ${maxp}°C  ${f} MHz"
  sleep 12
done

echo "== phase 2: two threads (cpu0, cpu8) for 180 s"
start=$(date +%s)
burn 0 180; p1=$!; burn 8 180; p2=$!
for t in 5 10 15 30 45 60 90 120 150 175; do
  while [ $(( $(date +%s) - start )) -lt "$t" ]; do sleep 0.5; done
  echo "$(printf '%4s' "$t")s  pkg $(pkg)°C  P-cores $(pcore_spread)°C  $(freq 0)/$(freq 8) MHz  $(fans)"
done
wait "$p1" "$p2" 2>/dev/null

echo "== phase 3: recovery"
start=$(date +%s)
for t in 2 5 10 20 40 60; do
  while [ $(( $(date +%s) - start )) -lt "$t" ]; do sleep 0.5; done
  echo "+$(printf '%3s' "$t")s  pkg $(pkg)°C  P-cores $(pcore_spread)°C  $(fans)"
done
echo "package throttle events since boot: $(cat /sys/devices/system/cpu/cpu0/thermal_throttle/package_throttle_count)"
