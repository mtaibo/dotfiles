# Desktop cooling: overheating CPU (Dec 2026)

The desktop's CPU runs far too hot. This is what was measured, what it points to, what the repo does about it and what is still open. Rerun the test in [`scripts/cooling-test.sh`](../scripts/cooling-test.sh) after any hardware change and add the numbers below.

## Hardware

| Part | What |
|---|---|
| CPU | Intel Core i7-13700K (8 P-cores, 8 E-cores; P-cores up to 5.3–5.4 GHz) |
| Cooler | All-in-one liquid cooler, several years old, never serviced; pump on `CPU_FAN` |
| Board | Gigabyte B760M DS3H DDR4 (BIOS code `8ARPT044`, Rev. 1.0 BIOS line), Super I/O ITE IT8689E |
| GPU | Gigabyte RTX 4070 Eagle OC, 12 GB |
| RAM | 16 GB DDR4 |
| BIOS | **F14** (Sep 15 2023), CPU microcode 0x133 loaded by Linux |

## Symptoms

- Far Cry 6 at 1440p High stuck around 80 fps with the GPU at ~40 % load: two game threads pegged at 100 %, so CPU-bound.
- CPU package at **93–98 °C** in that game, cores up to 94 °C; **~260,000 thermal-throttle events in the first hour** after boot (167 in 5 s while playing).
- Steam unpacking a download alone (about 6 cores) also took it to 100 °C.
- A soft whine from inside the case, suspected to be the liquid cooler's pump.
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

## Diagnosis

**The liquid loop works. The problem is heat getting from the die into the cold plate: dried thermal paste, uneven or weak mounting pressure, or the LGA1700 socket bending the CPU.**

- **A weak loop** (pump not moving enough, air in the loop, clogged radiator) lets the liquid heat up. The CPU temperature then rises over minutes and falls slowly when the load stops. Here the liquid barely warms (idle is 29 °C before and 34 °C after three minutes of load, even with the fans at ~900 rpm), and the pump answers the load.
- **A bad die-to-plate contact** makes everything happen in seconds, and that is what all three tests show: 34 → 100 °C in 3 s with 8 threads, 70 → 37 °C in 2 s when the load stops.
- About 10 °C between the coolest and hottest P-core with one thread each fits uneven contact.
- Test 3 agrees: faster fans flattened the slow creep (they cool the liquid) but did nothing for the single-core peaks, because the liquid wasn't the bottleneck.
- The whine is probably the pump or a little air, but the pump spins and ramps, so it isn't failing.
- Not separable from here: how much comes from the paste and how much from the 13700K's own high voltage on BIOS F14 (no Intel Default Settings). Package power needs root (RAPL/turbostat), so there is no °C-per-watt figure.

## What the repo does about it

- `modules/nixos/desktop/steam.nix`: while gamemode runs, `cpu-game-cap` caps every core at 4.9 GHz. The top bins need the most voltage and were only causing heat and throttling.
- `modules/nixos/desktop/motherboard.nix`:
  - Out-of-tree `it87` driver for the IT8689E, installed under `updates/` so depmod prefers it over the kernel's (which says "No such device"). It gives `sensors` the pump (`fan1`) and the case fans (`fan2`–`fan4`). Module changes only apply after a reboot.
  - `fan-curve.service`: case fans (pwm2–4) follow the CPU: 30 % up to 45 °C, 50 % at 65, 70 % at 75, 100 % from 85; up 10 points per 2 s at most, down 2. The pump is left to the board. Stopping the service hands the fans back to the BIOS curve.
- `modules/home/desktop/waybar.nix`: CPU and GPU temperatures next to the clock; the tooltip has the pump and fan speeds.
- Far Cry 6's `gamerprofile.xml` (in its Proton prefix, backup `.bak-2026-12-01` next to it): custom quality with geometry and vegetation on medium (the CPU-heavy ones), everything else ultra, a 100 fps lock and the free HD texture pack (DLC 2432590).

## Still to do

1. **Repaste the CPU** (planned Dec 1 2026): clean the old paste off the CPU and the cold plate with isopropyl alcohol, apply new paste (a pea-sized dot or an X: the 13700K is long), tighten the screws crosswise, a little at a time and evenly, and dust the radiator. Then rerun `scripts/cooling-test.sh` and add the results here. Phases 1 and 2 should drop by roughly 10–15 °C if the paste was the cause.
2. If repasting barely helps: an **LGA1700 contact frame** (~€10), which stops the socket's latch bending the CPU.
3. **BIOS update** (below), then enable Resizable BAR and the Intel Default Settings profile.

## BIOS update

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

1. Copy `B760MDS3HDDR4.F25` to the root of a FAT32 USB stick.
2. Reboot, press **Del** for the BIOS, open **Q-Flash** (**End**), choose *Update BIOS* and pick the file. Don't power off during the update: it takes a few minutes and may reboot more than once.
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
