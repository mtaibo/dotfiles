"""status: live full-screen system monitor (temperatures, load, disks, network)."""

import json
import os
import platform
import re
import select
import shutil
import signal
import subprocess
import sys
import termios
import threading
import time
import tty
import unicodedata
from collections import deque
from dataclasses import asdict
from datetime import datetime
from pathlib import Path

import psutil

from activity import Use, read_activity

IS_MAC = sys.platform == "darwin"
IS_TTY = sys.stdout.isatty()
CORES = psutil.cpu_count() or 1
HISTORY = 1200
MAX_WIDTH = 180
TWO_COLUMNS = 92
INTERVALS = [0.5, 1.0, 2.0, 5.0]

# Same thresholds as the bar: orange from 80 °C, red from 90 °C (CPU) / 83 °C (GPU).
WARM, HOT_CPU, HOT_GPU = 80, 90, 83


def read(path: str) -> str:
    try:
        return Path(path).read_text(encoding="utf-8", errors="replace").strip("\0\n ")
    except OSError:
        return ""


def run(cmd: list[str], timeout: float = 5) -> str:
    try:
        res = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, text=True, errors="replace", timeout=timeout)
        return res.stdout if res.returncode == 0 else ""
    except (OSError, subprocess.SubprocessError):
        return ""


# Follows the bar's ES/EN switch (modules/home/desktop/language.nix).
EN = read(os.environ.get("XDG_RUNTIME_DIR", "/nonexistent") + "/system-language") == "en"


def t(es: str, en: str) -> str:
    return en if EN else es


def read_batteries() -> list[tuple[str, float, bool]]:
    """(label, percent, plugged in) of the computer's battery and of its wireless devices."""
    if IS_MAC:
        battery = psutil.sensors_battery()
        return [("Mac", battery.percent, bool(battery.power_plugged))] if battery else []
    own, devices = [], []
    for path in sorted(Path("/sys/class/power_supply").glob("*")):
        lines = read(f"{path}/uevent").splitlines()
        info = dict(line.removeprefix("POWER_SUPPLY_").split("=", 1) for line in lines if "=" in line)
        if info.get("TYPE", "") != "Battery" or not info.get("CAPACITY", "").isdigit():
            continue
        plugged = info.get("STATUS", "") in ("Charging", "Full", "Not charging")
        if info.get("SCOPE", "") != "Device":
            own.append((t("Portátil", "Laptop"), float(info.get("CAPACITY", "")), plugged))
        elif info.get("ONLINE", "") != "0":  # Switched off, a device keeps its last level.
            model = info.get("MODEL_NAME", "")
            kinds = {"mouse": t("Ratón", "Mouse"), "keyboard": t("Teclado", "Keyboard"), "controller": t("Mando", "Controller")}
            name = next((kind for word, kind in kinds.items() if word in model.lower()), model or t("Dispositivo", "Device"))
            devices.append((name, float(info.get("CAPACITY", "")), plugged))
    return own + devices


# ── Text ────────────────────────────────────────────────────────────────────

ANSI_RE = re.compile(r"\x1b\[[0-9;]*m")


def paint(code: str, text: str) -> str:
    return f"\x1b[{code}m{text}\x1b[0m"


def accent(text: str) -> str:
    return paint("34", text)


def dim(text: str) -> str:
    return paint("90", text)


def faint(text: str) -> str:
    return paint("2;90", text)


def bold(text: str) -> str:
    return paint("1", text)


def heat(value: float, warm: float, hot: float, text: str, normal: str = "") -> str:
    code = "31" if value >= hot else "33" if value >= warm else normal
    return paint(code, text) if code else text


def char_width(ch: str) -> int:
    if unicodedata.combining(ch):
        return 0
    return 2 if unicodedata.east_asian_width(ch) in "WF" else 1


def width(text: str) -> int:
    return sum(char_width(c) for c in ANSI_RE.sub("", text))


def fit(text: str, size: int) -> str:
    """Pad or cut `text` to exactly `size` columns, keeping its colours."""
    w = width(text)
    if w <= size:
        return text + " " * (size - w)
    out, used, pos = [], 0, 0
    while pos < len(text):
        m = ANSI_RE.match(text, pos)
        if m:
            out.append(m.group())
            pos = m.end()
            continue
        cw = char_width(text[pos])
        if used + cw > size - 1:
            break
        out.append(text[pos])
        used += cw
        pos += 1
    return "".join(out) + "\x1b[0m" + ("…" if size > 0 else "") + " " * max(0, size - used - 1)


def spread(left: str, right: str, size: int) -> str:
    room = size - width(right)
    if room < 4:
        return fit(left, size)
    return fit(left, room) + right


def num(value: float, digits: int = 0) -> str:
    text = f"{value:.{digits}f}"
    return text if EN else text.replace(".", ",")


def size_str(n: float) -> str:
    for unit in ("B", "KiB", "MiB", "GiB"):
        if n < 1000:
            return f"{num(n, 1 if n < 10 and unit != 'B' else 0)} {unit}"
        n /= 1024
    return f"{num(n, 1)} TiB"


def usage_str(used: float, total: float) -> str:
    return f"{size_str(used)} {dim('/ ' + size_str(total))}"


def duration(seconds: float) -> str:
    m = int(seconds) // 60
    d, h, m = m // 1440, m // 60 % 24, m % 60
    return (f"{d} d " if d else "") + (f"{h} h " if d or h else "") + f"{m} min"


def bar(pct: float, size: int, warm: float = 101, hot: float = 101) -> str:
    size = max(0, size)
    filled = max(0, min(size, round(pct / 100 * size)))
    return heat(pct, warm, hot, "━" * filled, "34") + faint("━" * (size - filled))


BRAILLE = os.environ.get("TERM") == "xterm-kitty"
LEFT_DOTS = (0x40, 0x04, 0x02, 0x01)
RIGHT_DOTS = (0x80, 0x20, 0x10, 0x08)


def graph(values: deque, cols: int, rows: int, top: float = 100) -> list[str]:
    """Filled area, newest sample on the right: braille with two samples per column in
    kitty, plain blocks with one elsewhere (phone fonts often lack braille)."""
    if cols <= 0 or rows <= 0:
        return []
    if not BRAILLE:
        tail = list(values)[-cols:]
        eighths = [max(1, min(rows * 8, round(v / top * rows * 8))) for v in tail]
        pad = " " * (cols - len(tail))
        return [accent(pad + "".join(" ▁▂▃▄▅▆▇█"[max(0, min(8, e - row * 8))] for e in eighths)) for row in reversed(range(rows))]
    tail = list(values)[-cols * 2:]
    tail = [-1.0] * (cols * 2 - len(tail)) + tail
    levels = [0 if v < 0 else max(1, min(rows * 4, round(v / top * rows * 4))) for v in tail]
    lines = []
    for row in range(rows):
        base = (rows - 1 - row) * 4
        chars = []
        for c in range(cols):
            bits = 0
            for level, dots in ((levels[2 * c], LEFT_DOTS), (levels[2 * c + 1], RIGHT_DOTS)):
                for i in range(4):
                    if level > base + i:
                        bits |= dots[i]
            chars.append(chr(0x2800 + bits) if bits else " ")
        lines.append(accent("".join(chars)))
    return lines


def card(title: str, note: str, body: list[str], w: int, h: int = 0) -> list[str]:
    """Rounded box with its title (and a grey note on the right) in the top edge."""
    inner = w - 4
    body = body + [""] * (h - 2 - len(body))
    note = fit(note, min(width(note), max(0, w - width(title) - 11))) if note else ""
    tail = f" {dim(note)} {faint('─╮')}" if note.strip() else faint("─╮")
    line = "─" * (w - 4 - width(title) - width(tail))
    top = f"{faint('╭─')} {bold(title)} {faint(line)}{tail}"
    rows = [f"{faint('│')} {fit(row, inner)} {faint('│')}" for row in body]
    return [top, *rows, faint("╰" + "─" * (w - 2) + "╯")]


# ── Data ────────────────────────────────────────────────────────────────────

class Poller:
    """Runs a slow reader in its own thread, so it can never freeze the screen."""

    def __init__(self, fn, every: float, default):
        self.value = default
        self.ready = threading.Event()
        self._fn = fn
        self._every = every
        threading.Thread(target=self._run, daemon=True).start()

    def _run(self) -> None:
        while True:
            try:
                self.value = self._fn()
            except Exception:
                pass  # keep the last good value
            self.ready.set()
            time.sleep(self._every)


def cpu_name() -> str:
    if IS_MAC:
        name = run(["/usr/sbin/sysctl", "-n", "machdep.cpu.brand_string"])
    else:
        m = re.search(r"^model name\s*:\s*(.+)$", read("/proc/cpuinfo"), re.M)
        name = m.group(1) if m else read("/proc/device-tree/model")
    name = re.sub(r"\((R|TM)\)|\d+th Gen|\bCPU\b|@.*| Rev .*", "", name)
    return " ".join(name.split()) or platform.machine()


def os_name() -> str:
    if IS_MAC:
        return f"macOS {platform.mac_ver()[0]}"
    m = re.search(r'^PRETTY_NAME="?([^"\n]+)', read("/etc/os-release"), re.M)
    return re.sub(r"\s*\(.*\)", "", m.group(1)) if m else "Linux"


def number(text: str) -> float | None:
    try:
        return float(text)
    except ValueError:
        return None


SMI = shutil.which("nvidia-smi") or shutil.which("nvidia-smi", path="/run/current-system/sw/bin")


def read_gpu() -> dict:
    if IS_MAC:
        return read_mac_gpu()
    fields = "name,utilization.gpu,temperature.gpu,clocks.gr,power.draw,fan.speed,memory.used,memory.total"
    out = run([SMI, f"--query-gpu={fields}", "--format=csv,noheader,nounits"])
    if not out:
        return {}
    name, *rest = [part.strip() for part in out.splitlines()[0].split(",")]
    load, temp, mhz, watts, fan, used, total = map(number, rest)
    mib = 1024 ** 2
    return {
        "name": re.sub(r"NVIDIA |GeForce ", "", name), "load": load, "temp": temp, "mhz": mhz, "watts": watts,
        "fan": fan, "used": used and used * mib, "total": total and total * mib,
    }


def read_mac_gpu() -> dict:
    """Apple Silicon has no public sensor tool, but fastfetch reads the SMC without root."""
    found: dict = {}
    out = run(["fastfetch", "-c", "none", "-s", "cpu:gpu", "--cpu-temp", "--gpu-temp", "--gpu-driver-specific", "--format", "json"])
    for item in json.loads(out or "[]"):
        result = item.get("result")
        if item.get("type") == "CPU" and isinstance(result, dict):
            found["cpu_temp"] = result.get("temperature")
        elif item.get("type") == "GPU" and result:
            found |= {"name": result[0].get("name"), "load": result[0].get("coreUsage"), "temp": result[0].get("temperature")}
    return found


def read_processes() -> list[tuple[str, int, float, float]]:
    """Processes grouped by name: (name, how many, CPU % of the machine, private memory)."""
    groups: dict[str, list] = {}
    for proc in psutil.process_iter(["name", "cpu_percent", "memory_info"]):
        info = proc.info
        name = "".join(c for c in info["name"] or "?" if c.isprintable())
        # Nix wrappers: ".tailscaled-wrapped", often cut to 15 characters.
        name = re.sub(r"^\.(.+?)(-(un)?w[a-z]*)?$", r"\1", name)
        mem = info["memory_info"]
        if not IS_MAC and mem and not mem.rss:
            name = "kernel"  # its threads have no memory of their own
        entry = groups.setdefault(name, [0, 0.0, 0.0])
        entry[0] += 1
        entry[1] += (info["cpu_percent"] or 0.0) / CORES
        entry[2] += max(0, mem.rss - getattr(mem, "shared", 0)) if mem else 0
    return [(name, *entry) for name, entry in groups.items()]


def mounts(network: bool) -> list[tuple[str, str]]:
    if IS_MAC:
        if network:
            return []
        external = [p.mountpoint for p in psutil.disk_partitions() if p.mountpoint.startswith("/Volumes/")]
        return [(t("Sistema", "System"), "/System/Volumes/Data")] + [(Path(m).name, m) for m in external]
    found, seen = [], set()
    for p in sorted(psutil.disk_partitions(all=True), key=lambda p: len(p.mountpoint)):
        if network:
            wanted = p.fstype.startswith("fuse.tpcloud")
        else:
            wanted = p.device.startswith("/dev/") and not re.match(r"/(boot|efi)\b", p.mountpoint) and p.fstype != "squashfs"
        if wanted and p.device not in seen:
            seen.add(p.device)
            found.append((t("Sistema", "System") if p.mountpoint == "/" else Path(p.mountpoint).name, p.mountpoint))
    return found


def read_disks(network: bool) -> list[tuple[str, float, float]]:
    disks = []
    for label, mount in mounts(network):
        try:
            usage = psutil.disk_usage(mount)
        except OSError:
            continue
        if usage.total:
            disks.append((label, usage.used, usage.used + usage.free))
    return disks


def read_network() -> dict:
    if IS_MAC:
        m = re.search(r"interface: (\S+)", run(["/sbin/route", "-n", "get", "default"]))
        iface = m.group(1) if m else ""
    else:
        routes = [line.split() for line in read("/proc/net/route").splitlines()[1:]]
        routes = [r for r in routes if r[1] == "00000000" and r[7] == "00000000"]
        iface = min(routes, key=lambda r: int(r[6]))[0] if routes else ""
    addrs = psutil.net_if_addrs().get(iface, [])
    ip = next((a.address for a in addrs if a.family.name == "AF_INET"), "")
    app = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"
    binary = shutil.which("tailscale") or (app if os.path.exists(app) else None)
    tail = None
    if binary:
        state = json.loads(run([binary, "status", "--json"]) or "{}")
        ips = (state.get("Self") or {}).get("TailscaleIPs") or []
        tail = next((i for i in ips if ":" not in i), "") if state.get("BackendState") == "Running" else ""
    return {"iface": iface, "ip": ip, "tailscale": tail}


class Monitor:
    def __init__(self) -> None:
        self.cpu_name = cpu_name()
        self.os = os_name()
        self.host = platform.node().split(".")[0]
        self.cpu_hist: deque = deque(maxlen=HISTORY)
        self.gpu_hist: deque = deque(maxlen=HISTORY)
        self.mem_hist: deque = deque(maxlen=HISTORY)
        self.down_hist: deque = deque(maxlen=HISTORY)
        self.up_hist: deque = deque(maxlen=HISTORY)
        self.read_rate = self.write_rate = 0.0
        self._last_net: tuple | None = None
        self._last_disk: tuple | None = None
        self.gpu = Poller(read_gpu, 3 if IS_MAC else 1, {}) if SMI or IS_MAC else None
        self.procs = Poller(read_processes, 2, [])
        self.local_disks = Poller(lambda: read_disks(False), 15, [])
        self.net_disks = Poller(lambda: read_disks(True), 30, [])
        self.net = Poller(read_network, 10, {})
        self.activity = Poller(read_activity, 5, []) if not IS_MAC else None
        psutil.cpu_percent(percpu=True)

    def wait_ready(self) -> None:
        for p in (self.gpu, self.procs, self.local_disks, self.net, self.activity):
            if p:
                p.ready.wait(1)

    @staticmethod
    def _rates(last: tuple | None, now: tuple) -> tuple[float, float]:
        """(first, second) bytes per second; zero when the source changed or restarted."""
        if not last or last[0] != now[0] or now[1] <= last[1]:
            return 0.0, 0.0
        secs = now[1] - last[1]
        return max(0.0, (now[2] - last[2]) / secs), max(0.0, (now[3] - last[3]) / secs)

    def sample(self) -> None:
        now = time.monotonic()
        self.cores = psutil.cpu_percent(percpu=True)
        self.cpu = sum(self.cores) / max(1, len(self.cores))
        self.cpu_hist.append(self.cpu)
        try:
            freq = psutil.cpu_freq()
        except (OSError, RuntimeError, NotImplementedError):
            freq = None
        self.mhz = freq.current if freq else 0
        self.load = os.getloadavg()[0]
        self.mem = psutil.virtual_memory()
        self.swap = psutil.swap_memory()
        self.mem_hist.append(self.mem.percent)
        self.gpu_hist.append((self.gpu.value.get("load") if self.gpu else 0) or 0)
        self.batteries = read_batteries()

        iface = self.net.value.get("iface")
        counters = psutil.net_io_counters(pernic=True).get(iface)
        current = (iface, now, counters.bytes_recv, counters.bytes_sent) if counters else None
        down, up = self._rates(self._last_net, current) if current else (0.0, 0.0)
        self._last_net = current
        self.down_hist.append(down)
        self.up_hist.append(up)

        io = psutil.disk_io_counters()
        current = ("disk", now, io.read_bytes, io.write_bytes) if io else None
        self.read_rate, self.write_rate = self._rates(self._last_disk, current) if current else (0.0, 0.0)
        self._last_disk = current
        self._sensors()

    def _sensors(self) -> None:
        """Fill temps [(label, low, high, warm, hot)] and fans [(label, rpm)]."""
        gpu = self.gpu.value if self.gpu else {}
        sensors = psutil.sensors_temperatures() if hasattr(psutil, "sensors_temperatures") else {}
        self.cpu_temp = gpu.get("cpu_temp")
        for chip in ("coretemp", "k10temp", "cpu_thermal"):
            if sensors.get(chip):
                readings = sensors[chip]
                package = [s.current for s in readings if s.label.startswith(("Package", "Tctl"))]
                self.cpu_temp = package[0] if package else max(s.current for s in readings)
                break
        self.temps = []
        if self.cpu_temp:
            self.temps.append(("CPU", self.cpu_temp, self.cpu_temp, WARM, HOT_CPU))
        if gpu.get("temp"):
            self.temps.append(("GPU", gpu["temp"], gpu["temp"], WARM, HOT_GPU))
        drives = [s.current for s in sensors.get("nvme", []) if s.label in ("Composite", "")]
        for i, temp in enumerate(drives):
            self.temps.append(("SSD" if len(drives) == 1 else f"SSD {i + 1}", temp, temp, 70, 80))
        # The board doesn't say what each of its sensors measures (one follows the CPU): show their range.
        board = [s.current for chip, items in sensors.items() if chip.startswith("it8689") for s in items if 0 < s.current < 120]
        if board:
            self.temps.append((t("Placa", "Board"), min(board), max(board), WARM, HOT_CPU))

        self.fans = []
        chips = psutil.sensors_fans() if hasattr(psutil, "sensors_fans") else {}
        for chip, items in chips.items():
            # On the desktop's board the first header (CPU_FAN) is the AIO pump.
            pump = chip.startswith("it8689")
            for i, fan in enumerate(items):
                if pump and i == 0:
                    label = t("Bomba", "Pump")
                else:
                    label = fan.label or f"{t('Ventilador', 'Fan')} {len(self.fans) + (0 if pump else 1)}"
                self.fans.append((label, fan.current))


# ── Screen ──────────────────────────────────────────────────────────────────

class Screen:
    def __init__(self, mon: Monitor):
        self.m = mon
        self.by_memory = False
        self.paused = False
        self.interval = 1.0
        self.scroll = 0
        self.overflow = 0

    def header(self, w: int) -> list[str]:
        m, now = self.m, datetime.now()
        days = t("lun mar mié jue vie sáb dom", "Mon Tue Wed Thu Fri Sat Sun").split()
        months = t("ene feb mar abr may jun jul ago sep oct nov dic", "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec").split()
        clock = bold(now.strftime("%H:%M:%S"))
        if w >= 70:
            clock = dim(f"{days[now.weekday()]} {now.day} {months[now.month - 1]}  ") + clock
        up = t("encendido", "up") + " " + duration(time.time() - psutil.boot_time())
        info = [m.os, up] if w < 100 else [m.os, platform.release(), up]
        left = f"{accent('●')} {bold(m.host)}  {dim(' · '.join(info))}"
        return [" " + spread(left, clock, w - 2) + " ", ""]

    @staticmethod
    def use_parts(use: Use) -> list[str]:
        """What someone is doing: playing, locked, the programs open."""
        parts = []
        if use.game:
            parts.append(paint("32", t("jugando a ", "playing ") + use.game) + dim(f" {t('desde hace', 'for')} {duration(use.seconds)}"))
        if use.session and not use.active:
            parts.append(dim(t("sesión en segundo plano", "session in the background")))
        elif use.locked:
            parts.append(dim(t("sesión bloqueada", "session locked")))
        elif not use.session:
            parts.append(dim(t("sin sesión en la pantalla", "no session on the screen")))
        if use.programs:
            parts.append(", ".join(use.programs))
        return parts or [dim(t("sesión abierta", "session open"))]

    def activity(self, w: int, h: int = 0) -> list[str]:
        """Who is using the computer; nothing on those without a screen."""
        uses = self.m.activity.value if self.m.activity else []
        if not uses:
            return []
        name = max(width(use.name) for use in uses) + 3
        body = []
        for use in uses:
            parts = self.use_parts(use)
            line = dim(" · ").join(parts)
            # On a phone, one thing per row.
            rows = [line] if name + width(line) <= w - 4 else parts
            body += [(bold(fit(use.name, name)) if i == 0 else " " * name) + row for i, row in enumerate(rows)]
        return card(t("Actividad", "Activity"), "", body, w, h)

    def battery(self, w: int, h: int = 0) -> list[str]:
        """One bar per battery, red when it's running out; nothing without any."""
        if not self.m.batteries:
            return []
        inner, body = w - 4, []
        name = min(max(10, *(width(label) + 2 for label, _, _ in self.m.batteries)), inner // 2)
        for label, pct, plugged in self.m.batteries:
            low = pct <= 15 and not plugged
            state = t("cargando", "charging") if plugged and pct < 100 else t("cargada", "charged") if plugged else ""
            value = f"{num(pct):>4} %"
            value = (paint("31", value) if low else value) + (f"  {dim(state)}" if state else "")
            size = max(0, inner - name - width(value))
            filled = max(0, min(size, round(pct / 100 * size)))
            body.append(f"{dim(fit(label, name))}{paint('31' if low else '32', '━' * filled)}{faint('━' * (size - filled))}{value}")
        return card(t("Batería", "Battery"), "", body, w, h)

    def cpu(self, w: int, rows: int) -> list[str]:
        m, inner = self.m, w - 4
        parts = [bold(f"{num(m.cpu)} %".ljust(5))]
        if m.cpu_temp:
            parts.append(heat(m.cpu_temp, WARM, HOT_CPU, f"{num(m.cpu_temp)} °C"))
        if m.mhz:
            parts.append(dim(f"{num(m.mhz / 1000, 1)} GHz"))
        parts.append(dim(f"{t('carga', 'load')} {num(m.load, 2)}"))
        cores = "".join("▁▂▃▄▅▆▇█"[min(7, int(c / 12.5))] for c in m.cores)
        label = dim(f"{len(m.cores)} {t('hilos', 'threads')}")
        body = ["   ".join(parts), *graph(m.cpu_hist, inner, rows), spread(label, accent(cores), inner)]
        return card("CPU", m.cpu_name, body, w)

    def gpu(self, w: int, rows: int) -> list[str]:
        g, inner = self.m.gpu.value, w - 4
        parts = [bold(f"{num(g.get('load') or 0)} %".ljust(5))]
        if g.get("temp"):
            parts.append(heat(g["temp"], WARM, HOT_GPU, f"{num(g['temp'])} °C"))
        if g.get("mhz"):
            parts.append(dim(f"{num(g['mhz'])} MHz"))
        if g.get("watts"):
            parts.append(dim(f"{num(g['watts'])} W"))
        if g.get("fan") is not None:
            parts.append(dim(f"{t('vent.', 'fan')} {num(g['fan'])} %"))
        body = ["   ".join(parts), *graph(self.m.gpu_hist, inner, rows)]
        body.append(self.meter("VRAM", g["used"] or 0, g["total"], inner) if g.get("total") else "")
        return card("GPU", g.get("name") or "", body, w)

    @staticmethod
    def meter(label: str, used: float, total: float, w: int) -> str:
        pct = used / total * 100 if total else 0
        name = min(10, w // 4)
        size = w - name - 26
        value = usage_str(used, total)
        value = " " * (19 - width(value)) + value
        if size < 4:
            return spread(dim(fit(label, name)), value, w)
        return f"{dim(fit(label, name))}{bar(pct, size, 80, 92)} {num(pct):>3} % {value}"

    def memory(self, w: int, rows: int) -> list[str]:
        m, inner = self.m, w - 4
        body = [self.meter("RAM", m.mem.total - m.mem.available, m.mem.total, inner)]
        if m.swap.total:
            body.append(self.meter("Swap", m.swap.used, m.swap.total, inner))
        return card(t("Memoria", "Memory"), "", body + graph(m.mem_hist, inner, rows), w)

    @staticmethod
    def pairs(cells: list[tuple[str, str]], w: int) -> list[str]:
        """Label/value cells, two per row."""
        half = (w - 3) // 2
        sizes = (half, w - 3 - half)
        rows = [cells[i:i + 2] for i in range(0, len(cells), 2)]
        return ["   ".join(spread(dim(label), value, size) for (label, value), size in zip(row, sizes)) for row in rows]

    def temps(self, w: int) -> list[str]:
        m, inner, body = self.m, w - 4, []
        for label, low, high, warm, hot in m.temps:
            value = f"{num(high)} °C" if round(low) == round(high) else f"{num(low)}–{num(high)} °C"
            size = inner - 10 - 11
            # The bar's colour follows this sensor's own limits, on a 0–100 °C scale.
            filled = max(0, min(size, round(high / 100 * size)))
            line = heat(high, warm, hot, "━" * filled, "34") + faint("━" * (size - filled))
            body.append(f"{dim(fit(label, 10))}{line}{heat(high, warm, hot, f'{value:>11}')}")
        body += self.pairs([(label, f"{rpm} {dim('rpm')}") for label, rpm in m.fans], inner)
        return card(t("Temperaturas", "Temperatures"), "", body or [dim(t("Sin sensores", "No sensors"))], w)

    def disks(self, w: int) -> list[str]:
        m, inner = self.m, w - 4
        body = [self.meter(label, used, total, inner) for label, used, total in m.local_disks.value + m.net_disks.value]
        speeds = [(t("Lectura", "Read"), m.read_rate), (t("Escritura", "Write"), m.write_rate)]
        body += self.pairs([(label, f"{size_str(rate)}/s") for label, rate in speeds], inner)
        return card(t("Discos", "Disks"), "", body, w)

    def network(self, w: int) -> list[str]:
        m, inner, net = self.m, w - 4, self.m.net.value
        if not net.get("iface"):
            return card(t("Red", "Network"), "", [dim(t("Sin conexión", "Not connected"))], w)
        size, body = inner - 26, []
        for label, hist in ((t("Bajada", "Down"), m.down_hist), (t("Subida", "Up"), m.up_hist)):
            top = max(100 * 1024, *list(hist)[-max(1, size * 2):], 0)
            line = graph(hist, size, 1, top)[0] if size > 3 else ""
            body.append(spread(f"{dim(fit(label, 10))}{line}", f"{size_str(hist[-1])}/s", inner))
        body.append(spread(dim(t("IP local", "Local IP")), net["ip"], inner))
        if net["tailscale"] is not None:
            body.append(spread(dim("Tailscale"), net["tailscale"] or dim(t("Desconectado", "Disconnected")), inner))
        return card(t("Red", "Network"), net["iface"], body, w)

    def processes(self, w: int, rows: int) -> list[str]:
        inner = w - 4
        key = 3 if self.by_memory else 2
        procs = sorted(self.m.procs.value, key=lambda p: (p[key], p[3]), reverse=True)[:rows]
        name = min(32, inner - 22)
        size = inner - name - 22
        body = []
        for label, count, cpu, mem in procs:
            title = label + (dim(f" ×{count}") if count > 1 else "")
            pct = mem / self.m.mem.total * 100 if self.by_memory else cpu
            line = fit(accent("━" * round(min(100, pct) / 100 * size)), size) if size > 3 else " " * max(0, size)
            body.append(f"{fit(title, name - 1)} {line}{num(cpu, 1):>8} % {size_str(mem):>11}")
        order = t("por memoria", "by memory") if self.by_memory else t("por CPU", "by CPU")
        return card(t("Procesos", "Processes"), order, body, w, rows + 2)

    def body(self, w: int, space: int) -> list[str]:
        """Lay the cards out, giving spare rows to the graphs and the process list."""
        has_gpu = bool(self.m.gpu and self.m.gpu.value)

        def build(rows: int, count: int) -> list[str]:
            if w < TWO_COLUMNS:
                out = self.activity(w) + self.battery(w) + self.cpu(w, rows) + (self.gpu(w, rows) if has_gpu else [])
                out += self.temps(w) + self.memory(w, 0) + self.network(w) + self.disks(w)
                return out + self.processes(w, count)
            lw = (w - 1) // 2
            rw = w - 1 - lw
            h = max(len(self.activity(lw)), len(self.battery(rw)))
            if self.activity(lw) and self.battery(rw):
                top = [f"{a} {b}" for a, b in zip(self.activity(lw, h), self.battery(rw, h))]
            else:
                top = self.activity(w) + self.battery(w)
            if has_gpu:
                out = [f"{a} {b}" for a, b in zip(self.cpu(lw, rows), self.gpu(rw, rows))]
            else:
                out = self.cpu(w, rows)
            left = self.temps(lw) + self.disks(lw)
            net = self.network(rw)
            right = self.memory(rw, max(0, len(left) - len(self.memory(rw, 0)) - len(net))) + net
            left += [" " * lw] * (len(right) - len(left))
            return top + out + [f"{a} {b}" for a, b in zip(left, right)] + self.processes(w, count)

        rows, count = 3, 5
        spare = space - len(build(rows, count))
        if spare < 0:
            return build(2, count)
        add = min(spare, 5)
        count, spare = count + add, spare - add
        add = min(spare // (2 if has_gpu and w < TWO_COLUMNS else 1), 5)
        rows, spare = rows + add, spare - add * (2 if has_gpu and w < TWO_COLUMNS else 1)
        return build(rows, count + min(spare, 15))

    def footer(self, w: int) -> str:
        order = t("ordenar por CPU", "sort by CPU") if self.by_memory else t("ordenar por memoria", "sort by memory")
        keys = [("q", t("salir", "quit")), ("m", order), (t("espacio", "space"), t("seguir", "resume") if self.paused else t("pausa", "pause")), ("+/-", f"{num(self.interval, 1 if self.interval < 1 else 0)} s")]
        if self.overflow:
            keys.insert(1, ("↑↓", t("mover", "scroll")))
        state = paint("33", t("En pausa", "Paused")) if self.paused else ""
        return " " + spread("   ".join(f"{bold(k)} {dim(label)}" for k, label in keys), state, w - 2)

    def frame(self, cols: int, lines: int) -> list[str]:
        w = max(30, min(cols, MAX_WIDTH))
        space = max(1, lines - 3)
        body = self.body(w, space)
        self.overflow = max(0, len(body) - space)
        self.scroll = max(0, min(self.scroll, self.overflow))
        view = body[self.scroll:self.scroll + space]
        view += [""] * (space - len(view))
        margin = " " * ((cols - w) // 2)
        return [fit(margin + line, cols) for line in [*self.header(w), *view, self.footer(w)][:lines]]

    def key(self, data: bytes) -> bool:
        """Apply a key press; False means quit."""
        if data in (b"q", b"Q", b"\x1b", b"\x03", b"\x04", b""):
            return False
        if data in (b"m", b"M"):
            self.by_memory = not self.by_memory
        elif data == b" ":
            self.paused = not self.paused
        elif data in (b"+", b"=", b"-"):
            step = INTERVALS.index(self.interval) + (1 if data == b"-" else -1)
            self.interval = INTERVALS[max(0, min(len(INTERVALS) - 1, step))]
        elif data in (b"\x1b[A", b"\x1bOA", b"k"):
            self.scroll -= 1
        elif data in (b"\x1b[B", b"\x1bOB", b"j"):
            self.scroll += 1
        return True


def live(mon: Monitor, screen: Screen) -> None:
    fd = sys.stdin.fileno()
    saved = termios.tcgetattr(fd)
    # A resize only needs to wake `select` up; the frame reads the size itself.
    wake_r, wake_w = os.pipe()
    os.set_blocking(wake_w, False)
    signal.set_wakeup_fd(wake_w, warn_on_full_buffer=False)
    signal.signal(signal.SIGWINCH, lambda *_: None)
    signal.signal(signal.SIGTSTP, signal.SIG_IGN)
    for sig in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, lambda *_: sys.exit(0))
    try:
        tty.setcbreak(fd)
        sys.stdout.write("\x1b[?1049h\x1b[?25l\x1b[?7l\x1b[2J")
        due = time.monotonic() + screen.interval
        while True:
            cols, lines = os.get_terminal_size()
            # Synchronized update: the terminal shows each frame whole, without flicker.
            rows = "\r\n".join(screen.frame(cols, lines))
            sys.stdout.write(f"\x1b[?2026h\x1b[H{rows}\x1b[J\x1b[?2026l")
            sys.stdout.flush()
            timeout = None if screen.paused else max(0, due - time.monotonic())
            ready = select.select([fd, wake_r], [], [], timeout)[0]
            if wake_r in ready:
                os.read(wake_r, 1024)
            if fd in ready:
                before = screen.interval
                if not screen.key(os.read(fd, 32)):
                    return
                if screen.interval != before:
                    due = time.monotonic() + screen.interval
            if not screen.paused and time.monotonic() >= due:
                mon.sample()
                due = time.monotonic() + screen.interval
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, saved)
        try:
            sys.stdout.write("\x1b[?7h\x1b[?25h\x1b[?1049l")
            sys.stdout.flush()
        except OSError:
            pass  # the terminal is already gone


def main(argv: list[str]) -> int:
    if any(a in ("-h", "--help") for a in argv):
        print(t("Uso: status [--once]\n\nMonitor del sistema en tiempo real. Se cierra con q o Ctrl+C.\n  --once   imprime una sola vez y sale",
                "Usage: status [--once]\n\nLive system monitor. Close it with q or Ctrl+C.\n  --once   print it a single time and exit"))
        return 0
    if argv == ["--activity"]:
        # For `desktop-control info`.
        print(json.dumps([asdict(use) for use in read_activity()], ensure_ascii=False))
        return 0
    if [a for a in argv if a != "--once"]:
        print(t("status: opción desconocida (prueba --help)", "status: unknown option (try --help)"), file=sys.stderr)
        return 2
    mon = Monitor()
    screen = Screen(mon)
    mon.wait_ready()
    mon.sample()
    if "--once" in argv or not IS_TTY or not sys.stdin.isatty():
        time.sleep(1)
        mon.procs.value = read_processes()
        mon.sample()
        w = max(30, min(shutil.get_terminal_size((120, 40)).columns, MAX_WIDTH))
        text = "\n".join(screen.header(w) + screen.body(w, 45))
        print(text if IS_TTY else ANSI_RE.sub("", text))
        return 0
    try:
        live(mon, screen)
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
