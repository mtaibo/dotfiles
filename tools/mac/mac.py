"""mac: keeps the MacBook working with the lid closed, watched for heat, battery and time.

Runs on the Mac itself and, over SSH, from the desktop and the Pi."""

import json
import os
import re
import shlex
import signal
import socket
import subprocess
import sys
import threading
import time
from dataclasses import dataclass
from pathlib import Path

from fastfetch import degrees, read_sensors
from tui import Message, Terminal, fmt_duration, last_line, run, ssh_open, ssh_options

# Injected by tools/lib at build time.
ON_PI = "@onPi@" == "1"
IS_MAC = sys.platform == "darwin"

HOST, USER = "100.102.130.49", "migueltaibo"
BIN = f"/etc/profiles/per-user/{USER}/bin"
STATE = Path(f"/Users/{USER}/.local/state/mac/awake")
# Written by the guard (root): that it's alive and why it last put the Mac to sleep.
REPORT = Path("/var/run/mac-guard.json")
# On the other computers: a `mac on` waiting for the Mac to wake up. Gone after a reboot.
WAITING = Path(os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}") / "mac-waiting.json"

HOURS, MAX_HOURS = 8, 24
CPU_LIMIT, BATTERY_HEAT, HEAT_SECONDS = 95, 45, 120
LOW_BATTERY = 20
TICK = 30
WAIT_HOURS = 2

ASLEEP = "○ Dormido, apagado o sin conexión"
USAGE = "uso: mac [on [2h | 90m] | off | status | claude | keychain]"

if IS_MAC:
    # SSH's forced command and launchd start with almost no PATH.
    os.environ["PATH"] = f"{BIN}:/run/current-system/sw/bin:/usr/bin:/bin:/usr/sbin:/sbin:{os.environ.get('PATH', '')}"


# ── The Mac's own readings ──────────────────────────────────────────────────

@dataclass
class Readings:
    lid_closed: bool = False
    cpu: float | None = None
    battery_temp: float | None = None
    battery: int | None = None
    plugged: bool = True
    # Apple's own verdict; only root can ask for it.
    pressure: str = ""


def read_lid() -> bool:
    return bool(re.search(r'"AppleClamshellState" = Yes', run(["ioreg", "-r", "-k", "AppleClamshellState", "-d", "1"])[1]))


def lid_hides_screen() -> bool:
    """The lid is closed with no other screen in use (macOS says so: closing it would mean sleeping)."""
    out = run(["ioreg", "-r", "-k", "AppleClamshellState", "-d", "1"])[1]
    return '"AppleClamshellState" = Yes' in out and '"AppleClamshellCausesSleep" = Yes' in out


def read_all(root: bool = False) -> Readings:
    r = Readings(lid_closed=read_lid())
    sensors = read_sensors()
    r.cpu, r.battery_temp = degrees(sensors.get("cpu")), degrees(sensors.get("battery"))
    batt = run(["pmset", "-g", "batt"])[1]
    m = re.search(r"(\d+)%", batt)
    r.battery = int(m.group(1)) if m else None
    r.plugged = "'Battery Power'" not in batt
    if root:
        m = re.search(r"pressure level: (\w+)", run(["powermetrics", "-n", "1", "-i", "1", "-s", "thermal"])[1])
        r.pressure = m.group(1) if m else ""
    return r


def sleep_disabled() -> bool:
    return bool(re.search(r"SleepDisabled\s+1", run(["pmset", "-g"])[1]))


def read_json(path: Path) -> dict:
    try:
        data = json.loads(path.read_text())
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def read_state() -> dict:
    """{"until": time, "by": "miguel" | "crc"} while the mode is on."""
    state = read_json(STATE)
    return state if isinstance(state.get("until"), (int, float)) else {}


def guard_alive() -> bool:
    return time.time() - read_json(REPORT).get("at", 0) < TICK * 4


# ── Turning it on and off, on the Mac ───────────────────────────────────────

def enable(seconds: float, by: str) -> str:
    """Returns the error, if any."""
    # Just awake, the guard needs a moment to report again.
    patience = time.monotonic() + 8
    while not guard_alive() and time.monotonic() < patience:
        time.sleep(0.5)
    if not guard_alive():
        return "El vigilante de temperatura no está funcionando: haz update en el Mac"
    until, state = time.time() + seconds, read_state()
    if by == "crc" and state:
        # What Miguel asked for by hand stays his; crc only makes it last longer.
        by, until = state.get("by", by), max(until, state["until"])
    STATE.parent.mkdir(parents=True, exist_ok=True)
    tmp = STATE.with_suffix(".tmp")
    tmp.write_text(json.dumps({"until": until, "by": by}))
    tmp.replace(STATE)
    code, _, err = run(["sudo", "-n", "/usr/bin/pmset", "disablesleep", "1"])
    if code:
        STATE.unlink(missing_ok=True)
        return f"No se pudo activar: {last_line(err) or 'pmset ha fallado'}"
    return ""


def sleep_now(delay: int) -> None:
    # Later, so an SSH connection gets its answer first.
    subprocess.Popen(["/bin/sh", "-c", f"sleep {delay}; exec /usr/bin/pmset sleepnow"], stdin=subprocess.DEVNULL,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)


def disable(by: str) -> str:
    """Back to normal sleep; with the lid closed, asleep right away. Returns the error, if any."""
    if by == "crc" and read_state().get("by") != "crc":
        return ""
    was_on = sleep_disabled()
    STATE.unlink(missing_ok=True)
    code, _, err = run(["sudo", "-n", "/usr/bin/pmset", "disablesleep", "0"])
    if code:
        return f"No se pudo desactivar: {last_line(err) or 'pmset ha fallado'}"
    if was_on and read_lid():
        sleep_now(3)
    return ""


# ── Guard: a root daemon (modules/darwin/lid-closed.nix) ────────────────────

class Guard:
    """Decides when the mode has to end."""

    def __init__(self) -> None:
        self.hot_since: float | None = None

    def reason(self, state: dict, r: Readings, now: float, clock: float) -> str:
        """Why it must stop now, or "". `now` is wall time; `clock` only moves forward."""
        if now >= state["until"]:
            return "se acabó el tiempo"
        # The clock went back, or someone wrote nonsense.
        if state["until"] - now > (MAX_HOURS + 1) * 3600:
            return "la hora límite no era válida"
        if r.battery is not None and r.battery < LOW_BATTERY and not r.plugged:
            return f"quedaba un {r.battery} % de batería"
        if r.pressure in ("Trapping", "Sleeping"):
            return "macOS avisó de calor crítico"
        hot = ""
        if r.cpu is not None and r.cpu >= CPU_LIMIT:
            hot = f"la CPU estaba a {r.cpu:.0f} °C"
        elif r.battery_temp is not None and r.battery_temp >= BATTERY_HEAT:
            hot = f"la batería estaba a {r.battery_temp:.0f} °C"
        if not hot:
            self.hot_since = None
            return ""
        if self.hot_since is None:
            self.hot_since = clock
        return hot if clock - self.hot_since >= HEAT_SECONDS else ""


def watch_lid(seconds: float, dark: bool) -> bool:
    """Waits, turning the screen off when the lid is closed: with sleep disabled macOS leaves it on.
    Once each time, so whoever turns it on from outside keeps it. Returns whether it did."""
    end = time.monotonic() + seconds
    # The monotonic clock stops while the Mac sleeps. Once awake again, the guard reports at once:
    # it may only be awake for a few seconds, and `mac on` needs to know the guard is alive.
    offset = time.time() - time.monotonic()
    while (left := end - time.monotonic()) > 0 and time.time() - time.monotonic() - offset < 10:
        if not read_state():
            time.sleep(min(left, 5))
            dark = False
            continue
        closed = lid_hides_screen()
        if closed and not dark:
            closed = run(["pmset", "displaysleepnow"])[0] == 0
        dark = closed
        time.sleep(min(left, 2))
    return dark


def guard() -> int:
    judge, last, retries, dark = Guard(), read_json(REPORT), 0, False
    while True:
        started = time.time()
        try:
            state = read_state()
            if state:
                reason = judge.reason(state, read_all(root=True), time.time(), time.monotonic())
                if reason:
                    print(f"{time.strftime('%F %T')} sleep restored: {reason}", flush=True)
                    last = {"reason": reason, "reason_at": time.time()}
                    STATE.unlink(missing_ok=True)
                    judge.hot_since, retries = None, 3
            else:
                judge.hot_since = None
            if not read_state() and sleep_disabled():
                run(["pmset", "disablesleep", "0"])
            if retries and not read_state() and read_lid():
                run(["pmset", "sleepnow"])
                retries -= 1
            else:
                retries = 0
            tmp = REPORT.with_suffix(".tmp")
            tmp.write_text(json.dumps({**last, "at": time.time()}))
            tmp.chmod(0o644)
            tmp.replace(REPORT)
        except Exception as e:  # it must outlive any bad reading
            print(f"{time.strftime('%F %T')} {type(e).__name__}: {e}", flush=True)
        dark = watch_lid(TICK, dark)
        if time.time() - started > TICK * 3:
            retries = 0  # it did sleep, and it's awake again because someone wants it to be


# ── What the menu and the other computers read ──────────────────────────────

def local_info() -> dict[str, str]:
    r, state, report = read_all(), read_state(), read_json(REPORT)
    info = {"lid": "closed" if r.lid_closed else "open", "awake": "1" if state and sleep_disabled() else "0", "guard": "1" if guard_alive() else "0"}
    if info["awake"] == "1":
        info["left"] = str(max(0, int(state["until"] - time.time())))
    if r.cpu is not None:
        info["cpu"] = f"{r.cpu:.0f}"
    if r.battery_temp is not None:
        info["battery_temp"] = f"{r.battery_temp:.0f}"
    if r.battery is not None:
        info["battery"], info["plugged"] = str(r.battery), str(int(r.plugged))
    if run(["pgrep", "-x", r"\.claude-wrapped|claude"])[0] == 0:
        info["claude"] = "1"
    if report.get("reason") and time.time() - report.get("reason_at", 0) < 86400:
        info["last"] = f"{time.strftime('%H:%M', time.localtime(report['reason_at']))} {report['reason']}"
    return info


def remote(action: str, timeout: float = 20) -> tuple[int, str, str]:
    # The Pi's key goes straight to `mac control` there, which only takes these words.
    return run(["ssh", *ssh_options(), f"{USER}@{HOST}", action if ON_PI else f"{BIN}/mac {action}"], timeout)


def is_up() -> bool:
    if IS_MAC:
        return True
    try:
        with socket.create_connection((HOST, 22), timeout=2):
            return True
    except OSError:
        return False


def read_info() -> dict[str, str]:
    if IS_MAC:
        return local_info()
    code, out, _ = remote("info")
    return dict(line.split("=", 1) for line in out.splitlines() if "=" in line) if code == 0 else {}


def switch(on: bool, seconds: float = HOURS * 3600) -> str:
    if IS_MAC:
        return enable(seconds, "miguel") if on else disable("miguel")
    code, out, err = remote(f"on {int(seconds // 60)}m" if on else "off")
    if code == 255 and "denied" not in err or "timed out" in err:
        return ASLEEP  # it fell asleep halfway
    return "" if code == 0 else last_line(err) or last_line(out) or "El Mac no responde"


# ── Asleep: waiting for it to wake up, from the other computers ─────────────
# Plugged in, macOS wakes up for a few seconds about every 15 minutes; not every time is long enough to answer.

def read_waiting() -> dict:
    """{"pid", "seconds", "until"} while a `mac on` is waiting."""
    waiting = read_json(WAITING)
    try:
        os.kill(waiting["pid"], 0)
    except (KeyError, TypeError, OSError):
        return {}
    return waiting


def start_waiting(seconds: float) -> str:
    """Leaves it waiting in the background, in place of any other. Returns the error, if any."""
    try:
        WAITING.unlink(missing_ok=True)
        job = subprocess.Popen([sys.executable, os.path.abspath(__file__), "wait"], stdin=subprocess.DEVNULL,
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        tmp = WAITING.with_suffix(".tmp")
        tmp.write_text(json.dumps({"pid": job.pid, "seconds": seconds, "until": time.time() + WAIT_HOURS * 3600}))
        tmp.replace(WAITING)
    except OSError as e:
        return f"No se pudo dejar esperando: {e}"
    return ""


def stop_waiting() -> bool:
    was = bool(read_waiting())
    WAITING.unlink(missing_ok=True)
    return was


def wait_and_enable() -> int:
    """The background half: it goes on for as long as the file names it."""
    def mine() -> dict:
        waiting = read_json(WAITING)
        return waiting if waiting.get("pid") == os.getpid() else {}

    patience = time.monotonic() + 5
    while not mine() and time.monotonic() < patience:
        time.sleep(0.1)
    while (waiting := mine()) and time.time() < waiting["until"]:
        if is_up() and not switch(True, waiting["seconds"]):
            if mine():
                WAITING.unlink(missing_ok=True)
            elif not read_waiting():
                switch(False)  # cancelled while it was being turned on
            return 0
        time.sleep(1)
    if waiting:
        WAITING.unlink(missing_ok=True)
    return 1


def session(action: str) -> str:
    """Opens something of the Mac's in this terminal: "status", "claude" or "" (a shell)."""
    try:
        if IS_MAC:
            code, cut = subprocess.run(["status" if action == "status" else "crc"]).returncode, False
        else:
            code, cut = ssh_open(f"{USER}@{HOST}", f"{'' if ON_PI else BIN + '/mac '}{action}" if action else "")
    except OSError as e:
        return f"No se pudo abrir: {e}"
    if cut:
        return "Se ha cortado la conexión con el Mac"
    return "" if code == 0 or not action else "No se pudo abrir: haz update en el Mac"


def waiting_line(waiting: dict) -> str:
    return f"Esperando a que despierte para activarlo {fmt_duration(waiting['seconds'])} (hasta las {time.strftime('%H:%M', time.localtime(waiting['until']))})"


def headline(info: dict[str, str]) -> tuple[str, str]:
    if not info:
        return "● Encendido", "32"
    if info.get("awake") == "1":
        return f"● Sigue despierto con la tapa cerrada · quedan {fmt_duration(int(info.get('left', '0')))}", "32"
    return "○ Al cerrar la tapa se duerme", "90"


def details(info: dict[str, str]) -> list[tuple[str, str]]:
    out = []
    heat = [f"{label} {info[key]} °C" for key, label in (("cpu", "CPU"), ("battery_temp", "batería")) if key in info]
    if heat:
        hot = int(info.get("cpu", "0")) >= CPU_LIMIT or int(info.get("battery_temp", "0")) >= BATTERY_HEAT
        out.append((" · ".join(heat), "31" if hot else "90"))
    elif info:
        out.append(("Sin lectura de temperatura", "33"))
    if "battery" in info:
        out.append((f"Batería {info['battery']} %" + (" · enchufado" if info.get("plugged") == "1" else ""), "90"))
    if info.get("lid") == "closed":
        out.append(("Tapa cerrada", "90"))
    if info.get("claude") == "1":
        out.append(("Claude está abierto", "90"))
    if "last" in info:
        at, _, reason = info["last"].partition(" ")
        out.append((f"Se durmió a las {at}: {reason}", "33"))
    if info.get("guard") == "0":
        out.append(("El vigilante no funciona: haz update en el Mac", "31"))
    return out


# ── Commands ────────────────────────────────────────────────────────────────

def parse_duration(text: str) -> float | None:
    m = re.fullmatch(r"(\d{1,4})(h|m)", text)
    seconds = int(m.group(1)) * (3600 if m.group(2) == "h" else 60) if m else 0
    return seconds if 60 <= seconds <= MAX_HOURS * 3600 else None


def summary() -> int:
    if not is_up():
        print(ASLEEP)
        if waiting := read_waiting():
            print(f"  {waiting_line(waiting)}")
        return 0
    info = read_info()
    print(headline(info)[0])
    for text, _ in details(info):
        print(f"  {text}")
    return 0


def cmd_on(seconds: float) -> int:
    error = switch(True, seconds) if is_up() else ASLEEP
    if error == ASLEEP:
        error = start_waiting(seconds)
        if not error:
            print("El Mac está dormido o sin conexión. Se activará en cuanto despierte.")
            print(f"Enchufado puede tardar media hora. Lo intenta durante {WAIT_HOURS} h, aunque cierres esto; mac off lo cancela.")
            return 0
    elif not error:
        stop_waiting()
    if error:
        print(error, file=sys.stderr)
        return 1
    print(f"Listo: puedes cerrar la tapa. Sigue despierto {fmt_duration(seconds)}.")
    print("No lo metas así en la mochila: no tiene ventilador.")
    return 0


def cmd_off() -> int:
    if stop_waiting() and not is_up():
        print("Cancelado: ya no se activará cuando despierte.")
        return 0
    error = switch(False) if is_up() else ASLEEP
    print(error or "Vuelve a dormirse como siempre al cerrar la tapa.", file=sys.stderr if error else sys.stdout)
    return 1 if error else 0


def cmd_control() -> int:
    """The Pi's forced SSH command: nothing beyond these words, and never a shell."""
    try:
        words = shlex.split(os.environ.get("SSH_ORIGINAL_COMMAND", ""))
    except ValueError:
        words = []
    if words[:1] == ["on"] and len(words) <= 2 or words in (["info"], ["off"], ["status"]):
        return main(words)
    if words in (["sessions"], ["sessions", "catch"], ["sessions", "catch", "auto"]) or words[:2] == ["sessions", "close"] and len(words) == 3:
        return subprocess.run(["crc-remote", *(words[1:] or ["list"])], stdin=subprocess.DEVNULL).returncode
    print("usage: info | on [2h | 90m] | off | status | sessions [catch [auto] | close <session>]", file=sys.stderr)
    return 2


# ── Menu ────────────────────────────────────────────────────────────────────

class State:
    def __init__(self) -> None:
        self.up: bool | None = None
        self.info: dict[str, str] = {}
        self.busy = ""
        self.waiting: dict = {}
        self.message = Message()
        self.wakeup = threading.Event()

    def poll(self) -> None:
        misses = 0
        while True:
            up = is_up()
            self.waiting = read_waiting()
            # One lost answer over mobile data doesn't mean it's asleep.
            misses = 0 if up else misses + 1
            if up:
                self.info = read_info() or self.info
                self.up = True
            elif misses >= 2 or self.up is None:
                self.up, self.info = False, {}
            self.wakeup.wait(5)
            self.wakeup.clear()

    def start(self, on: bool, hours: int = HOURS) -> None:
        self.busy = "Activando…" if on else "Desactivando…"

        def job() -> None:
            stop_waiting()
            error = switch(on, hours * 3600)
            self.info = (read_info() if not error and on else {}) or self.info
            if not on and not error:
                self.info["awake"] = "0"
            self.message.say(error or ("Listo: puedes cerrar la tapa" if on else "Vuelve a dormirse como siempre"))
            self.busy = ""
            self.wakeup.set()

        threading.Thread(target=job, daemon=True).start()


def options(st: State) -> list[tuple[str, str, str]]:
    acts: list[tuple[str, str]] = []
    if st.up is False and not st.busy:
        acts = [("Dejar de esperar", "cancel")] if st.waiting else [(f"Activarlo cuando despierte ({HOURS} h)", "wait")]
    if st.up and not st.busy:
        if st.info.get("awake") == "1":
            acts = [("Volver a dormir como siempre", "off")]
        else:
            acts = [(f"Seguir con la tapa cerrada ({HOURS} h)", "on"), ("Seguir con la tapa cerrada (2 h)", "on 2")]
        acts.append(("Ver el monitor", "status"))
        if not ON_PI:
            acts.append(("Sesiones de Claude", "claude"))
        if not ON_PI and not IS_MAC:
            acts.append(("Entrar por SSH", ""))
    return [(str(i + 1), label, action) for i, (label, action) in enumerate(acts)] + [("q", "Salir", "quit")]


def menu(st: State) -> str:
    confirm = 0.0
    with Terminal() as term:
        while True:
            if st.busy:
                head = (st.busy, "33")
            elif st.up is None:
                head = ("Buscando el Mac…", "90")
            else:
                head = headline(st.info) if st.up else (ASLEEP, "90")
            lines = [("MACBOOK", "title"), ("", ""), head, ("", "")]
            lines += [(f"[{key}] {label}", "key") for key, label, _ in options(st)]
            extra = details(st.info) if st.up else [(waiting_line(st.waiting), "33")] if st.waiting else []
            lines += ([("", "")] if extra else []) + extra + [("", ""), st.message.line()]
            term.draw(lines)
            key = term.key()
            if key is None:
                continue
            action = next((a for k, _, a in options(st) if k == key), None)
            if action in ("quit", "status", "claude", ""):
                return action
            if action in ("on", "on 2"):
                st.start(True, 2 if action == "on 2" else HOURS)
            elif action == "wait":
                error = start_waiting(HOURS * 3600)
                st.waiting = read_waiting()
                st.message.say(error or "Puedes cerrar esto: sigue esperando")
            elif action == "cancel":
                stop_waiting()
                st.waiting = {}
                st.message.say("Cancelado")
            elif action == "off":
                # Asleep with the lid closed, nobody can wake it from outside.
                if st.info.get("lid") == "closed" and time.monotonic() - confirm > 5:
                    confirm = time.monotonic()
                    st.message.say("Se dormirá y no podrás volver a entrar hasta abrir la tapa. Pulsa 1 otra vez")
                else:
                    st.start(False)


def cmd_keychain() -> int:
    """Over SSH the login keychain stays locked, and git, gh and code signing need it."""
    if not IS_MAC:
        print("Solo en el propio Mac: entra antes con ssh y ejecútalo ahí.", file=sys.stderr)
        return 1
    keychain = Path.home() / "Library/Keychains/login.keychain-db"
    if subprocess.run(["security", "unlock-keychain", str(keychain)]).returncode != 0:
        print("El llavero sigue bloqueado", file=sys.stderr)
        return 1
    print("Llavero desbloqueado")
    if subprocess.run(["gh", "auth", "status"], capture_output=True).returncode != 0:
        print("GitHub no responde o no acepta la sesión: prueba gh auth login", file=sys.stderr)
        return 1
    print("GitHub: sesión correcta")
    return 0


def main(argv: list[str]) -> int:
    interactive = sys.stdin.isatty() and sys.stdout.isatty()
    if not argv:
        if not interactive:
            return summary()
        signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
        signal.signal(signal.SIGHUP, lambda *_: sys.exit(129))
        st = State()
        threading.Thread(target=st.poll, daemon=True).start()
        while (action := menu(st)) != "quit":
            st.message.say(session(action))
        return 0
    if argv[0] == "on" and len(argv) <= 2:
        seconds = parse_duration(argv[1]) if len(argv) == 2 else HOURS * 3600
        if seconds is None:
            print(f"Duración no válida: entre 1m y {MAX_HOURS}h, por ejemplo 2h o 90m", file=sys.stderr)
            return 2
        return cmd_on(seconds)
    if argv == ["off"]:
        return cmd_off()
    if argv == ["status"]:
        if not interactive or not is_up():
            return summary()
        error = session("status")
        if error:
            print(error, file=sys.stderr)
            return summary()
        return 0
    if argv == ["claude"]:
        if ON_PI:
            print("Desde la Pi no: su clave no puede abrir sesiones en el Mac.", file=sys.stderr)
            return 1
        error = session("claude") if is_up() else ASLEEP
        print(error, end="\n" if error else "", file=sys.stderr)
        return 1 if error else 0
    if argv == ["keychain"]:
        return cmd_keychain()
    if argv == ["info"]:
        for key, value in read_info().items():
            print(f"{key}={value}")
        return 0
    if not IS_MAC and argv == ["wait"]:
        return wait_and_enable()
    if IS_MAC and argv == ["control"]:
        return cmd_control()
    if IS_MAC and argv == ["guard"]:
        return guard()
    if IS_MAC and argv in (["crc", "on"], ["crc", "off"]):
        error = enable(HOURS * 3600, "crc") if argv[1] == "on" else disable("crc")
        print(error, end="\n" if error else "", file=sys.stderr)
        return 1 if error else 0
    if argv[0] in ("-h", "--help", "help"):
        print(f"mac: el MacBook sigue funcionando con la tapa cerrada. Sin nada más abre el menú.\n{USAGE}")
        return 0
    print(USAGE, file=sys.stderr)
    return 2


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except KeyboardInterrupt:
        sys.exit(130)
