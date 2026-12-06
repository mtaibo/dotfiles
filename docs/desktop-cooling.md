# Desktop cooling: overheating CPU (Dec 2026)

The desktop's CPU ran far too hot (100 °C in games, constant throttling). This is what was measured, what it points to, what the repo does about it and what is still open. Rerun the test in [`scripts/cooling-test.sh`](../scripts/cooling-test.sh) after any hardware change and add the numbers below.

## Summary (Dec 1 2026)

- **Cause:** power, not the cooler. With the board's default limits the 13700K draws up to 241 W in bursts, and at ~0.3 °C per watt above the coolant that is 100 °C in about a second. The cooler, the paste and the contact are fine (test 6).
- **Fix:** the package is limited to **110 W** at all times and **90 W** while a game runs (gamemode). Desktop and 8-thread loads now stay around 80 °C; Far Cry 5 runs at 85–88 °C instead of 94–100 °C, with the same 100 fps (tests 6 and 7). Light loads still boost to 5.3 GHz.
- **Long sessions (Dec 2):** after ~2 h of play 90 W reached 94–97 °C again (test 8; not the coolant, which stays ~35 °C, but how hard the game loads a few cores), so the limit now also follows the temperature: it drops in 5 W steps while the ~20 s average is at 87 °C or more (down to 60 W) and climbs back when it's at 80 °C or less.
- **What didn't help:** new thermal paste (~3 °C), BIOS F25, the pump at full speed, capping the clock (4.0 GHz still drew 138 W). Undervolting is locked on F25.
- **Side fixes along the way:** case fans that ignored Linux on some boots (old it87 driver, fixed with upstream's), BIOS F25 with Resizable BAR and XMP, Ubisoft Connect hidden and closed with the game, and a waybar CPU temperature that no longer jumps with a single core.
- **BIOS is final** (see "BIOS settings now"): fans and limits are handled from Linux; no more BIOS changes are needed.

## Hardware

| Part | What |
|---|---|
| CPU | Intel Core i7-13700K (8 P-cores, 8 E-cores; P-cores up to 5.3–5.4 GHz) |
| Cooler | NZXT Kraken all-in-one (ring-lit pump with the NZXT logo, one NZXT 120 mm fan on the radiator: most likely a Kraken M22), several years old, never serviced; pump on `CPU_FAN`, radiator at the top of the case |
| Board | Gigabyte B760M DS3H DDR4 (BIOS code `8ARPT044`, Rev. 1.0 BIOS line), Super I/O ITE IT8689E |
| GPU | Gigabyte RTX 4070 Eagle OC, 12 GB |
| RAM | 16 GB DDR4, one Kingston KF3200C16D4/16GX (single channel), XMP 3200 |
| BIOS | **F25** since Dec 1 2026 (was F14, Sep 15 2023), microcode 0x137 |

## Airflow (checked by hand, Dec 2 2026)

Found by switching each `SYS_FAN` header off in turn and feeling the air:

| Header | Fan | Direction |
|---|---|---|
| `CPU_FAN` (fan1) | The AIO pump, in the block on the CPU | Moves the liquid, no airflow |
| `SYS_FAN1` (fan2) | One fan, rear wall, top | Exhaust |
| `SYS_FAN2` (fan3) | The radiator's only fan, top of the case | Intake: outside air through the radiator into the case |
| `SYS_FAN3` (fan4) | Triple front fan | Intake |

The radiator taking outside air is the best case for the CPU (coldest air available); flipping it to exhaust would feed it air warmed by the GPU. The air coming out under the radiator feels cold even while it works: ~2 m³/min carrying 90 W only warms 2–3 °C. The pump whines and tilting the case changes the sound (some air in the loop), but the coolant stays ~35 °C in games (test 9), so the radiator copes.

## Symptoms

- Far Cry 6 at 1440p High stuck around 80 fps with the GPU at ~40 % load: two game threads pegged at 100 %, so CPU-bound.
- CPU package at **93–98 °C** in that game, cores up to 94 °C; **~260,000 thermal-throttle events in the first hour** after boot (167 in 5 s while playing).
- Steam unpacking a download alone (about 6 cores) also took it to 100 °C.
- A soft whine from inside the case. It goes on with all three case fans off (Dec 2 2026), so it's the liquid cooler's pump. The radiator fan is clean.
- The GPU stays cool (54 °C at 81 % load): only the CPU has the problem.

## Tests

### Test 1: 8 threads, 25 s (BIOS fan curve)

Plain busy loops on 8 threads.

| Time | CPU | Pump | Case fans |
|---|---|---|---|
| 0 s | 34 °C | 2191 rpm | ~900 rpm, PWM 25 % |
| 3 s | **100 °C** (throttling) | 2732 | unchanged |
| 12–24 s | 98–100 °C | ~3850 | unchanged |
| +3 s after | **38 °C** | 3648 | unchanged |

The CPU jumps to its limit within 3 seconds and drops back within 3 seconds. The pump speeds itself up under load (its PWM stays at 25 %), so it is alive. The case fans never react: the BIOS curve left them at 25 % with the CPU at 100 °C.

### Test 2: `scripts/cooling-test.sh`, BIOS fan curve

| Phase | Result |
|---|---|
| Idle | 29 °C |
| One thread, 20 s per core (cores 0, 8, 16, 24, 28) | 59 / 63 / 66 / 64 / **69** °C |
| Two threads, 180 s | 70 °C at 5 s, then **64–74 °C**, creeping up a little |
| Recovery | **37 °C after 2 s**, 34 °C after 40 s |
| Pump | 2200 rpm idle, 3400–3700 under load |
| Fans | 660–960 rpm the whole time |

### Test 3: `scripts/cooling-test.sh`, Linux fan curve (`fan-curve.service`)

| Phase | Result |
|---|---|
| Idle | 33 °C, fans ~700 rpm (slower than the BIOS's "25 %") |
| One thread, 20 s per core | 67 / 67 / 70 / 69 / 68 °C |
| Two threads, 180 s | **64–70 °C, flat**, fans up to 1200–1430 rpm (PWM 51–63 %) |
| Recovery | 36 °C after 2 s; fans back to minimum after 40 s |

### Dec 1 afternoon: Far Cry 5 and fans that stopped responding

- Far Cry 5's benchmark at 1440p custom ultra held its 100 fps lock (99 average, 95 minimum) with the RTX 4070 at 51 °C, but the CPU sat at **99–100 °C the whole time** (before the repaste).
- The case fans were stuck at **~945 / 1045 / 730 rpm** whatever they were told: `fan-curve` was writing PWM 255, the driver reported `pwm_enable` 0 ("full speed"), and a manual test (service stopped, `pwm_enable` 1) gave the same rpm at 30 % (77), 98 % (250) and 100 % (255). - Two minutes after a reboot it was still the same: an 8-thread load took `fan-curve` from PWM 76 to 255 and the fans stayed at ~930 / 1035 / 720 rpm. **Ten minutes later they obeyed again**: ~700 / 740 / 555 rpm at 30 %, up to **1540 / 1980 / 1220 rpm** at 100 % within 15 s, and back down step by step. So the fans and headers do follow PWM; the IT8689E stops obeying now and then, for hours before the reboot and for minutes after it. Cause unknown at the time; found in test 5 (the old it87 driver).
- `fan-curve` now puts `pwm_enable` back to 1 whenever it changes and logs `fans not following` when the fans stay under 1100 rpm after 30 s at ≥ 90 % (`journalctl -u fan-curve`).
- Meanwhile the liquid isn't the problem: with the game open but idle, the CPU sat at 36–37 °C (it can't be colder than the coolant), and it drops from 100 to ~40 °C within 2–4 s of the load stopping.

### Test 4: after the repaste (Dec 1 2026, evening)

New thermal paste, same cooler and BIOS F14, `fan-curve` running. The fans followed the PWM this time.

8 threads, 30 s (as in test 1):

| Time | CPU | Pump | Case fans |
|---|---|---|---|
| 0 s | 30 °C | 2170 rpm | 720 / 735 / 535 rpm, PWM 29 % |
| 1 s | **100 °C** | 2170 | unchanged |
| 16–29 s | 100 °C, 5.1–5.3 GHz | ~3850 | 1590 / 1970 / 1210, PWM 100 % |
| +2 s after | 41 °C | 3835 | |
| +10 s after | 32 °C | 2800 | |

2509 throttle events in those 30 s.

`scripts/cooling-test.sh`:

| Phase | Result |
|---|---|
| Idle | 32 °C |
| One thread, 20 s per core | 63 / 64 / 67 / 65 / 67 °C (test 3: 67 / 67 / 70 / 69 / 68) |
| Two threads, 180 s | **64–71 °C**, P-cores up to 74 °C, fans 980–1360 rpm (PWM 48–61 %) |
| Recovery | 37 °C after 2 s, 34 °C after 10 s |

**The repaste barely helped:** about 3 °C less on one thread, phase 2 the same, and 8 threads still hit 100 °C within a second. That rules out dried paste as the main cause.

### Test 5: BIOS F25 and the case fans fixed (Dec 1 2026, night)

BIOS F25 (microcode 0x137), Intel Default Settings *Performance* (power limits 125 W / 241 W), Resizable BAR on, pump (`CPU_FAN`) on *Full Speed* in Smart Fan 6 (~3800 rpm all the time instead of 2200 idle).

- 8 threads, 30 s: still **100 °C within 1 s**, 5.0–5.2 GHz, ~1700 throttle events; 41–45 °C 2 s after. Neither the BIOS nor the faster pump changed it. (Read then as the contact being the bottleneck; test 6 showed it is the power.)
- **Why the case fans got stuck:** register dumps (`isadump 0xa45 0xa46`) showed the chip in manual mode with exactly the duty Linux wrote, yet on some boots the fans stayed at ~940 / 1015 / 750 rpm (the BIOS curve's speed) whatever the duty, on any Smart Fan 6 mode (*Auto*, *PWM*, *Voltage*). ACPI and OpenRGB weren't touching it; the `left manual mode` lines were only the driver reporting a duty of 255 as `pwm_enable` 0. Cause: on Gigabyte boards the IT8689E's firmware curve has extra vectors (banks 2–3) that override the manual duty, and nixpkgs' it87 (June 2024) doesn't know them ([frankcrawford/it87 #96](https://github.com/frankcrawford/it87/issues/96)). Upstream master (Nov 27 2026) disables them; with it the fans follow pwm2–4 from boot: 710 / 825 / 568 rpm at 30 %, 1550 / 1970 / 1236 at 99 %. The new driver names the sensor `it8689_<board id>`. Smart Fan 6 is left on *Voltage*.

### Test 6: power and temperature (Dec 1 2026, night)

BIOS F25, XMP on (DDR4-3200, one 16 GB module), 8 busy threads (one per P-core), 24 s per step, package power from turbostat (RAPL), idle 36 °C.

| Cap | Real MHz | Watts | P-cores average | Hottest (Core 12) |
|---|---|---|---|---|
| 2.0 GHz | 2000 | 21 | 38 °C | 40 °C |
| 3.0 GHz | 3000 | 44 | 46 °C | 50 °C |
| 3.5 GHz | 3500 | 77 | 59 °C | 68 °C |
| 4.0 GHz | 4000 | 139 | 82 °C | 93 °C |
| 4.5 GHz | 4494 | 158 | 87 °C | 100 °C |
| 5.3 GHz | 4964 | 152 | 86 °C | 100 °C (throttling) |

- The cooler moves a steady **~0.3 °C/W** (average core above idle per package watt) from 20 W to 158 W. A bad contact would be hot already at low power; it isn't (50 °C at 44 W).
- What makes it hot is the power: going from 3.5 to 4.0 GHz nearly doubles it (77 → 139 W). With the BIOS's 241 W short-term limit the CPU boosts until the hottest core hits 100 °C, which takes about a second.
- Core 12 runs ~10 °C above the others at every step and is the one that reaches 100 °C first: either a weaker spot in the contact or a leakier core. A contact frame might help that core; it doesn't explain the rest.
- **Undervolting is locked** on F25: MSR 0x150 offsets of −50 and −80 mV read back 0 and change nothing.
- **Power limits** (PL1 = PL2, full frequency): 125 W → 4.8 GHz, hottest core 86 °C; **110 W → 4.69 GHz, 80 °C**; 95 W → 4.48 GHz, 73 °C. A 4.0 GHz frequency cap drew 138 W and reached 93 °C, so limiting the power works far better than limiting the clock.
- XMP: memory stress (stress-ng, 4 × 1.86 GB, `--verify`, 10 min) passed with no errors.

### Test 7: Far Cry 5 with the power limits (Dec 1 2026, night)

Same settings as before (1440p, 100 fps lock, held at 100 fps the whole time), package temperature read every few seconds while playing.

- **110 W** (the boot limit): package pinned at its 110 W limit, ~25 % busy at 4.88 GHz, **94–99 °C**. Games are bursty: a few threads load the hottest cores hard, so 110 W is enough to reach 100 °C even when an 8-thread test at the same limit stays at 80 °C.
- **Clock caps** (30 s each, hottest core / package): 5.3 GHz 87/82 °C, 4.9 GHz 88/83, 4.6 GHz 87/85, 4.3 GHz 85/84. Capping the clock barely changes anything in-game either.
- **90 W** (gamemode's `cpu-game-cap`): **85–88 °C**, still 100 fps, a handful of throttle events per 10 s instead of constant throttling.
- The old 4.9 GHz cap had never applied: gamemoded's PATH has no `cat`, so the script exited with 127.

### Test 8: two hours of Far Cry 5 (Dec 2 2026)

Same game and settings, 90 W cap applied (`/run/cpu-game-cap` present), case fans at 100 % (1480 / 1960 / 1225 rpm), pump ~3730 rpm, GPU 51 °C at 125 W. After 2 h 06 min of play, one minute of samples every 5 s:

- Package **85–95 °C** (waybar average 93 °C), hottest core 83–92 °C at ~4.5 GHz average.
- The **least-loaded cores sat at 57–62 °C**; with the game open and idle at the start of a session they were at 36–37 °C (Dec 1).

Read at first as the coolant warming ~20 °C over the session, but those "least-loaded" cores were still busy with the game; test 9 measured the coolant directly and it stays ~35 °C. The 94–97 °C come from how the game loads a few cores (scenes, menus and loading screens load them hardest), not from a saturated radiator. Either way a fixed 90 W isn't always enough, so `cpu-power-limit` now lowers the limit while the temperature stays high (see "What the repo does about it").

### Test 9: 25 min of Far Cry 5, case open (Dec 2 2026)

90 W cap, logged every 10 s; radiator fan ~1950 rpm, pump ~3770 rpm the whole time.

- Package 80–85 °C within a minute, then **78–97 °C, mostly 80–90 °C**, for the rest; the 90–97 °C peaks line up with the GPU at 41–42 °C (menus, loading).
- Least-busy core 46–56 °C, flat from minute 5 on.
- **Coolant:** ~1 min after closing the game the coolest cores were at 32–35 °C (the board's ambient-side sensors read 28–29 °C). Cores at idle sit a couple of degrees above the coolant, so in-game it is around **35 °C, ~5–8 °C over the room air**: a healthy loop for 90 W, even on 120 mm and with some air inside.
- So the temperature is almost all between the hottest cores and the coolant (~50 °C at the hottest core in game, where a few threads carry the load): a bigger radiator would lower the coolant by a few degrees and the CPU by about as much, not by 20.


## Diagnosis

### Why it heats and cools in seconds

The heat comes out of the cores, a few square millimetres of silicon with almost no mass to store it. For the cooler to carry 150 W away, the heat has to cross the silicon, the solder, the lid, the paste and the cold plate, and that only happens with a large temperature difference between the core and the liquid. That difference builds up in well under a second when the load starts and is gone just as fast when it stops. The liquid, with far more mass, changes over minutes; that's why idle returns to 36–40 °C within 2–4 s.

Roughly: **core temperature ≈ coolant + 0.3 °C × package watts** (hottest core a bit more). 44 W → ~50 °C, 110 W → ~80 °C with an even load, 150 W → 100 °C. Any high-power desktop CPU behaves like this. A bad contact would also heat fast, but it would be hot at low power too and the °C per watt wouldn't be a straight line; here it is (test 6).

Games are worse than an even 8-thread load at the same power: a few threads load the hottest cores hard, so 110 W reached 94–99 °C in Far Cry 5 while the 8-thread test stayed at 80 °C. Hence 90 W while gaming.

### Before and after test 6

**Revised after test 6: the cooling works (~0.3 °C/W). The CPU hits 100 °C because, without limits, it boosts to 150–240 W, more than any ordinary cooler holds below 100 °C. A 110 W power limit fixes it. The repaste didn't help because the contact wasn't the bottleneck.** The points below are the reasoning before test 6; they still rule out the loop, but the "bad contact" reading was wrong: fast rises and falls come from the die's small size and high power density, not from a bad contact.

- **A weak loop** (pump not moving enough, air in the loop, clogged radiator) lets the liquid heat up. The CPU temperature then rises over minutes and falls slowly when the load stops. Here the liquid barely warms (idle is 29 °C before and 34 °C after three minutes of load, even with the fans at ~900 rpm), and the pump answers the load.
- **A bad die-to-plate contact** makes everything happen in seconds, and that is what all three tests show: 34 → 100 °C in 3 s with 8 threads, 70 → 37 °C in 2 s when the load stops.
- About 10 °C between the coolest and hottest P-core with one thread each fits uneven contact.
- Test 3 agrees: faster fans flattened the slow creep (they cool the liquid) but did nothing for the single-core peaks, because the liquid wasn't the bottleneck.
- The whine is probably the pump or a little air, but the pump spins and ramps, so it isn't failing.
- Not separable from here: how much comes from the paste and how much from the 13700K's own high voltage on BIOS F14 (no Intel Default Settings). Package power needs root (RAPL/turbostat), so there is no °C-per-watt figure.

## What the repo does about it

- `modules/nixos/desktop/steam.nix`:
  - While gamemode runs, `cpu-game-cap` lowers the package limit to 90 W and puts the previous limits back when the game ends (saved in `/run/cpu-game-cap`), test 7.
  - `ubisoft-quiet`: Far Cry 5's launch options are `ubisoft-quiet gamemoderun %command%`. It closes Ubisoft Connect 30 s after `FarCry5.exe` exits, so Steam stops showing the game as running. Before launch it also sets `"UseTakeFocus"="N"` under `[Software\\Wine\\X11 Driver]` in `$STEAM_COMPAT_DATA_PATH/pfx/user.reg`: Wine's default `UseTakeFocus=Y` advertises `WM_HINTS.input=False` + `WM_TAKE_FOCUS`, which Wine often drops during fullscreen `WM_STATE` transitions or while the hidden Ubisoft Connect window still holds Wine's foreground, leaving keyboard input dead under Hyprland/XWayland even though Hyprland shows the game as active. Flipping `UseTakeFocus=N` sets `WM_HINTS.input=True` so Hyprland calls `XSetInputFocus` directly and Wine updates its foreground window on `FocusIn`. As a safety net, while the game window is active in Hyprland, `ubisoft-quiet` verifies real X11 focus via `xdotool getwindowfocus`/`getwindowpid` and calls `xdotool windowfocus` if it drifted (no workspace bounce). In `hyprland.nix`, Wine's untitled floating tray window goes to `special:wine-tray silent` with `nofocus`, and Ubisoft Connect windows (`title:^(Ubisoft Connect.*)$`, including `Ubisoft Connect Notification`) go there with `noinitialfocus` and `suppressevent activate activatefocus` so they log in silently without stealing keyboard focus.
- `modules/nixos/desktop/motherboard.nix`:
  - Out-of-tree `it87` driver for the IT8689E, installed under `updates/` so depmod prefers it over the kernel's (which says "No such device"). It gives `sensors` the pump (`fan1`) and the case fans (`fan2`–`fan4`). Module changes only apply after a reboot.
  - `cpu-power-limit.service`: a loop that holds the package power limit (PL1 and PL2) at 110 W, or at 90 W while a game runs (`/run/cpu-game-cap`, tests 6 and 7). Every 5 s it averages the package temperature (~20 s): at 87 °C or more it lowers the limit 5 W (down to 60 W), at 80 °C or less it raises it 2 W back to that ceiling, waiting 15 s after each change (test 8). It also rewrites the limit if anything else changes it (resume, firmware, a rebuild). Every change is logged.
  - `fan-curve.service`: case fans (pwm2–4) follow the CPU: 30 % up to 45 °C, 50 % at 65, 70 % at 75, 100 % from 85; up 10 points per 2 s at most, down 2. The pump is left to the board. Stopping the service hands the fans back to the BIOS curve. Needs `SYS_FAN1–3` on *Voltage* in Smart Fan 6 (test 5); tops out at PWM 254 and logs `fans not following` if they don't speed up.
- `modules/home/desktop/waybar.nix`: CPU and GPU temperatures next to the clock; the tooltip has the pump and fan speeds. The CPU figure is the package temperature averaged over ~10 s, since the raw one jumps with whichever core is busy; the tooltip also shows the instant peak.
- Far Cry 5's `gamerprofile.xml` (same idea, backup `.bak-2026-12-01`): borderless 2560×1440, geometry and vegetation high, the rest ultra, TAA, no motion blur, FOV 90, 100 fps lock, HD textures (DLC 903840) on; Steam launch options `ubisoft-quiet gamemoderun %command%`.
- Far Cry 6's `gamerprofile.xml` (in its Proton prefix, backup `.bak-2026-12-01` next to it): custom quality with geometry and vegetation on medium (the CPU-heavy ones), everything else ultra, a 100 fps lock and the free HD texture pack (DLC 2432590).

## Checking it

- Power limits: `cat /sys/class/powercap/intel-rapl:0/constraint_{0,1}_power_limit_uw` → 110000000 each, at most 90000000 with a game open (and `/run/cpu-game-cap` present), lower when it runs hot. What the loop did: `journalctl -u cpu-power-limit -b` (one line per change, with the averaged temperature). If it keeps sitting at 60 W, the cooler is losing ground: check the radiator for dust and the fans.
- Real power and clocks while playing: `sudo turbostat --quiet --show Busy%,Bzy_MHz,PkgWatt --interval 5`.
- Fans: `journalctl -u fan-curve -b` should have no `fans not following`; the waybar tooltip shows pump and fan rpm. 30 % is ~700 rpm, 100 % ~1550–1970 rpm.
- Gamemode hooks: `journalctl --user -b | grep -i gamemode` if the 90 W cap doesn't apply (the old script failed silently with exit 127).
- Ubisoft Connect: `pgrep -a upc.exe` should be empty ~30 s after closing the game.
- Hot again at the same watts (well above 0.3 °C/W)? Then it is the cooler: rerun `scripts/cooling-test.sh` and compare with tests 4–6.

## Still to do

1. ~~Repaste the CPU~~: done Dec 1 2026, only ~3 °C better (test 4).
2. **Check the mounting:** the cold plate's protective film is off and the screws are tight (checked Dec 1 2026). Still to check, next time it comes apart: whether the paste print covers the whole IHS evenly. If it doesn't, an **LGA1700 contact frame** (~€10), which stops the socket's latch bending the CPU.
3. ~~BIOS update~~: F25 flashed Dec 1 2026 with Resizable BAR and Intel Default Settings on (test 5); it didn't change the temperatures. XMP on (DDR4-3200, stress test passed). Undervolting is locked. Watch for random crashes over the next days (unstable XMP).
4. ~~Case fans~~: fixed with the upstream it87 driver (test 5). If `journalctl -u fan-curve` shows `fans not following`, check the driver and that Smart Fan 6 is still on *Voltage*.
5. Optionally, once the BIOS is updated, a 30–60 min stability test to rule out degradation (see below).
6. **RAM in single channel:** one Kingston KF3200C16D4/16GX (16 GB) and three empty slots. A second module (same part, or its successor KF432C16BB/16) would give dual channel, which helps CPU-bound games; prices were very high in Dec 2026, so wait or buy used.
7. ~~Game cap~~: now a 90 W power limit instead of a 4.9 GHz clock cap (test 7), lowered on its own when it still runs hot (test 8). Still to check after a long session: where the limit settles (`journalctl -u cpu-power-limit -b`) and whether Far Cry 5 keeps its 100 fps there. If it sinks to 60–70 W, check the coolant as in test 9 (CPU temperature a minute after closing the game): well above ~35 °C means the AIO is losing liquid.

## Has it degraded?

Asked on Dec 1 2026, after months of gaming at 100 °C. Probably not much, but it can't be measured directly:

- 100 °C is the 13700K's TjMax: it throttles there by design. Raptor Lake's degradation (the Vmin shift) comes from the voltage old microcode requested, fixed from 0x12B.
- Linux has loaded microcode **0x133** early at every boot since at least Nov 19 2026 (as far back as the journal goes): `microcode: Updated early from: 0x0000011d`. What Windows loaded is unknown.
- No machine-check errors in the journal; the only segfaults are 28 from `xdg-desktop-portal` and one from `openrgb` (software bugs, not random crashes).
- Signs to watch: games crashing at random (e.g. "out of video memory" with VRAM to spare), Steam unpack/verify errors, builds that fail and pass on retry, Windows BSODs under load.
- Intel extended the warranty on boxed 13th/14th gen CPUs to 5 years for this issue.

## BIOS settings now

Flashed to F25 on Dec 1 2026 with Q-Flash; Secure Boot was still on afterwards (`sbctl status`). Everything else is *Load Optimized Defaults* plus:

| Setting | Value | Why |
|---|---|---|
| Intel Default Settings | *Performance* (125 W / 241 W) | Linux lowers it to 110 W / 90 W anyway |
| Above 4G Decoding, Re-Size BAR | *Enabled* | Resizable BAR (`nvidia-smi -q` BAR1: 16384 MiB instead of 256) |
| XMP | DDR4-3200 | stress-ng 10 min `--verify` passed |
| Intel PTT (fTPM) | *Enabled* | Windows 11 |
| CSM | *Disabled* | UEFI boot |
| Smart Fan 6, `CPU_FAN` (pump) | *Full Speed* | ~3800 rpm all the time; the pump is the board's, not Linux's |
| Smart Fan 6, `SYS_FAN1–3` | *Voltage* | `fan-curve` drives them from Linux |

If a BIOS reset ever happens, set these again; nothing else matters for this.

## BIOS update (how it was done)

Gigabyte's site sits behind Akamai and refuses scripted requests. [flashmyboard.com](https://flashmyboard.com/mb/Gigabyte_B760M_DS3H_DDR4_(rev._1.0)) lists the versions and links to Gigabyte's own download server.

| Version | What matters |
|---|---|
| F14 | Installed. Microcode 0x11D, new UI |
| F16 | LogoFAIL fix |
| F19 | **Intel Default Settings** as baseline, microcode **0x12B** (the Vmin-shift degradation fix) |
| F21 | Microcode **0x12F** + security fixes |
| F22 | DMA protection, VT-d and IOMMU on by default |
| F23 | Secure Boot on by default |
| **F25** | Latest (Sep 29 2026), microcode 0x137 |

F25 is downloaded on the desktop in `~/downloads/bios-b760m-ds3h-ddr4-f25/`: `B760MDS3HDDR4.F25` (16 MiB), from `https://download.gigabyte.com/FileList/BIOS/mb_bios_b760m-ds3h-ddr4_8arpt044_f25.zip` (zip sha256 `7edd063c77dbc8178a90b287d1358e60060f978d16219037fd050791d1f8a57d`). The image carries `B760M DS3H DDR4` and `8ARPT044F25`, the same board code as the installed F14. Linux reports the board revision as "x.x", so check the "REV" print on the board before flashing.

**Before flashing:** Secure Boot is on with lanzaboote's own keys plus Microsoft's (`sbctl status`). A BIOS update usually resets the keys to factory, and then NixOS won't boot until they're enrolled again. The keys stay in `/var/lib/sbctl`. The Windows partition isn't BitLocker-encrypted, so there's no recovery key to worry about.

Before flashing, check:
- The **REV** print on the board says 1.x (Linux can't tell). Gigabyte prints it in white (`REV: 1.0`), usually near the PCIe slots, where the GPU may hide it; the box label has it too. It isn't critical: the F25 image carries the same board code (`8ARPT044`) as the installed F14, and Q-Flash checks that code and refuses an image for another board.
- Write down whether **XMP** is on and the RAM speed: the update resets everything.
- No risk of a power cut during the flash.

1. Copy `B760MDS3HDDR4.F25` to the root of a FAT32 USB stick.
2. Reboot, press **Del** for the BIOS, open **Q-Flash** (**End**), choose *Update BIOS* and pick the file (full update, Intel ME included if it asks). Don't power off during the update: it takes a few minutes and may reboot more than once.
3. In the new BIOS:
   - *Load Optimized Defaults*.
   - *Settings → IO Ports*: **Above 4G Decoding** and **Re-Size BAR Support** on *Enabled*.
   - *Tweaker*: power profile **Intel Default Settings**, if it isn't already the default.
   - Turn XMP back on if the RAM used it.
   - Keep CSM off.
4. If NixOS doesn't boot because of Secure Boot:
   - *Boot → Secure Boot*: **Reset to Setup Mode** (or delete all keys).
   - Boot NixOS and run `sudo sbctl enroll-keys --microsoft` (Microsoft's keys keep Windows and Riot Vanguard working).
   - Reboot and turn Secure Boot back on.
5. If it boots straight into Windows, pick *Linux Boot Manager* from the boot menu (**F12**). The next `nixos-rebuild` puts it first again.
6. Check from Linux:
   - `cat /sys/class/dmi/id/bios_version` should say F25.
   - `nvidia-smi -q | grep -A2 "BAR1 Memory"` should show ~12 GB instead of 256 MiB (Resizable BAR).
   - `sbctl status` should show Secure Boot on.
   - Rerun `scripts/cooling-test.sh`.

### Resizable BAR

The CPU talks to the GPU's memory through a window called BAR1. Without Resizable BAR, that window is **256 MiB** wide. To send textures, geometry or other data to the GPU, the driver has to keep moving the window around the 12 GB of VRAM, or copy the data through an intermediate buffer. That costs CPU time. With Resizable BAR the window covers **all 12 GB**, so the CPU writes straight into any part of VRAM. DX12 games under Proton (vkd3d-proton) use this for their upload heaps, and the gain shows mostly in CPU-bound games, which is the desktop's case (Far Cry 6 is on NVIDIA's ReBAR list). It needs Above 4G Decoding (addresses above 4 GB for the window), Re-Size BAR in the BIOS, UEFI boot without CSM (already the case), and a card and driver that support it (the RTX 4070 and driver 580 do).
