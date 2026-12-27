"""desktop: turns the NixOS desktop on and off from the Mac and the Pi, with a small menu."""

import os
import select
import shlex
import shutil
import signal
import socket
import subprocess
import sys
import termios
import threading
import time
import tty
from pathlib import Path

# Injected by modules/home/desktop-cli.nix at build time.
ON_PI = "@onPi@" == "1"

HOST = "100.72.243.69"
SSH_PORT, SUNSHINE_PORT = 22, 47989
WAKE_LIMIT, OFF_LIMIT = 180, 90
USAGE = "uso: desktop [on [miguel|pablo] | off | status]"
USERS = {"miguel": "Miguel", "migueltaibo": "Miguel", "pablo": "Pablo", "pablotaibo": "Pablo"}

WOL = "~/.nix-profile/bin/wol"
SSH_OPTS = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5"]
# The Pi's key can only run desktop-control there (hosts/desktop/remote-play.nix).
PI_SSH = ["ssh", *SSH_OPTS, "-o", "IdentitiesOnly=yes", "-i", os.path.expanduser("~/.ssh/tphome"), f"migueltaibo@{HOST}"]
MAC_SSH = ["ssh", *SSH_OPTS, "desktop"]


def port_open(port: int, timeout: float = 2.0) -> bool:
    try:
        with socket.create_connection((HOST, port), timeout=timeout):
            return True
    except OSError:
        return False


def is_on() -> bool:
    return port_open(SSH_PORT)


def run(cmd: list[str], timeout: float = 15) -> tuple[int, str, str]:
    try:
        res = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=timeout)
        return res.returncode, res.stdout, res.stderr
    except (OSError, subprocess.TimeoutExpired) as e:
        return 1, "", str(e)


def control(action: str) -> tuple[int, str, str]:
    if ON_PI:
        return run([*PI_SSH, action])
    return run([*MAC_SSH, f"/run/current-system/sw/bin/desktop-control {action}"])


def read_info() -> dict[str, str]:
    """What the desktop says about itself; empty if it doesn't answer or lacks desktop-control."""
    code, out, _ = control("info")
    return dict(line.split("=", 1) for line in out.splitlines() if "=" in line) if code == 0 else {}


def monitor() -> str:
    """Opens the desktop's own `status` here until it's closed. Returns the error, if any."""
    base, action = (PI_SSH, "status") if ON_PI else (MAC_SSH, "/run/current-system/sw/bin/desktop-control status")
    start = time.monotonic()
    try:
        code = subprocess.run(["ssh", "-qt", "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=3", *base[1:], action]).returncode
    except OSError as e:
        return f"No se pudo abrir el monitor: {e}"
    # An outdated desktop refuses the terminal at once, with the same code as a lost connection.
    if code == 255 and time.monotonic() - start > 4:
        # Cut off while drawing: nobody put the terminal back.
        sys.stdout.write("\x1b[?2026l\x1b[?7h\x1b[?25h\x1b[?1049l")
        sys.stdout.flush()
        return "Se ha cortado la conexión con el sobremesa"
    return "" if code == 0 else "No se pudo abrir el monitor: haz update en el sobremesa"


def last_line(text: str) -> str:
    lines = [line.strip() for line in text.splitlines() if line.strip()]
    return lines[-1] if lines else ""


def wake(user: str) -> str:
    """Sends the Wake-on-LAN packet through the Pi. Returns the error, if any."""
    if ON_PI:
        code, _, err = run([os.path.expanduser(WOL), "desktop", user])
    else:
        code, _, err = run(["ssh", *SSH_OPTS, "tphome", f"{WOL} desktop {shlex.quote(user)}"])
    return "" if code == 0 else f"No se pudo encender: {last_line(err) or 'la Raspberry no responde'}"


def power_off() -> str:
    code, _, err = control("off") if ON_PI else run([*MAC_SSH, "systemctl", "poweroff"])
    # The connection may drop before the answer arrives.
    if code == 0 or "closed by remote host" in err:
        return ""
    return f"No se pudo apagar: {last_line(err) or 'el sobremesa no responde'}"


def fmt_duration(seconds: int) -> str:
    minutes = seconds // 60
    days, hours, minutes = minutes // 1440, minutes % 1440 // 60, minutes % 60
    if days:
        return f"{days} d {hours} h"
    return f"{hours} h {minutes} min" if hours else f"{minutes} min"


def mode_text(info: dict[str, str]) -> str:
    mode, _, user = info.get("mode", "").partition(" ")
    if mode == "remote":
        return f"modo remoto ({USERS.get(user, user)})"
    return "modo local" if mode == "local" else ""


def uses(info: dict[str, str]) -> list[str]:
    out = []
    if info.get("game") == "1":
        out.append("GTA VI")
    if info.get("stream") == "1":
        out.append("Moonlight")
    ssh = int(info.get("ssh", "0") or 0)
    if ssh:
        out.append("SSH" if ssh == 1 else f"SSH ×{ssh}")
    if info.get("claude") == "1":
        out.append("Claude")
    return out


def details(info: dict[str, str]) -> list[str]:
    if not info:
        return []
    out = []
    if info.get("uptime", "").isdigit():
        out.append(f"Encendido desde hace {fmt_duration(int(info['uptime']))}")
    user = info.get("user", "")
    out.append(f"Sesión: {USERS[user]}" if user in USERS else "En la pantalla de inicio de sesión")
    using = uses(info)
    out.append(f"En uso: {', '.join(using)}" if using else "Nadie lo está usando")
    return out


# Plain commands


def cmd_status() -> int:
    if not is_on():
        print("○ Apagado (o sin conexión)")
        return 0
    if sys.stdin.isatty() and sys.stdout.isatty():
        error = monitor()
        if not error:
            return 0
        print(error, file=sys.stderr)
        if not is_on():
            return 1
    info = read_info()
    mode = mode_text(info)
    print("● Encendido" + (f" · {mode}" if mode else ""))
    for line in details(info):
        print(f"  {line}")
    return 0


def cmd_on(user: str) -> int:
    if is_on():
        print("El sobremesa ya está encendido.")
        return 0
    error = wake(user)
    if error:
        print(error, file=sys.stderr)
        return 1
    print("Encendiendo el sobremesa", end="", flush=True)
    start = time.monotonic()
    while time.monotonic() - start < WAKE_LIMIT:
        if is_on():
            print("\nListo: ya puedes entrar.")
            return 0
        print(".", end="", flush=True)
        time.sleep(3)
    print("\nNo responde tras 3 min.")
    return 1


def cmd_off() -> int:
    if not is_on():
        print("El sobremesa ya está apagado (o sin conexión).")
        return 0
    error = power_off()
    print(error or "Apagando el sobremesa.", file=sys.stderr if error else sys.stdout)
    return 1 if error else 0


# Menu


class State:
    """What the menu shows, kept up to date by a background thread."""

    def __init__(self) -> None:
        self.on: bool | None = None
        self.info: dict[str, str] = {}
        self.sunshine = False
        self.pending = ""  # "on" | "off" while it boots or shuts down
        self.since = 0.0
        self.message = ""
        self.message_at = 0.0
        self.wakeup = threading.Event()

    def say(self, message: str) -> None:
        self.message, self.message_at = message, time.monotonic()

    def poll(self) -> None:
        misses, info_at = 0, 0.0
        while True:
            up = is_on()
            # One lost answer over mobile data doesn't mean it's off.
            misses = 0 if up else misses + 1
            if up or misses >= 2 or self.on is None:
                if up != self.on:
                    info_at = 0.0
                if not up:
                    self.info, self.sunshine = {}, False
                self.on = up
            if up and self.pending != "off" and time.monotonic() - info_at > 10:
                self.info = read_info() or self.info
                self.sunshine = not ON_PI and port_open(SUNSHINE_PORT)
                info_at = time.monotonic()
            self.settle()
            self.wakeup.wait(3)
            self.wakeup.clear()

    def settle(self) -> None:
        waited = time.monotonic() - self.since
        if self.pending == "on" and self.on:
            self.pending = ""
            self.say("Listo: ya puedes entrar")
        elif self.pending == "off" and self.on is False:
            self.pending = ""
            self.say("Apagado")
        elif self.pending == "on" and waited > WAKE_LIMIT:
            self.pending = ""
            self.say("No responde tras 3 min")
        elif self.pending == "off" and waited > OFF_LIMIT:
            self.pending = ""
            self.say("Sigue encendido: puede que algo le impida apagarse")

    def start(self, action: str, user: str = "miguel") -> None:
        self.pending, self.since, self.message = action, time.monotonic(), ""

        def job() -> None:
            error = wake(user) if action == "on" else power_off()
            if error:
                self.pending = ""
                self.say(error)
            self.wakeup.set()

        threading.Thread(target=job, daemon=True).start()


def options(st: State) -> list[tuple[str, str, str]]:
    """(key, label, action) for what can be done right now."""
    acts: list[tuple[str, str]] = []
    if not st.pending and st.on is False:
        acts = [("Encender", "on"), ("Encender como Pablo", "on pablo")]
    elif not st.pending and st.on:
        acts = [("Apagar", "off"), ("Ver el monitor", "status")]
        if not ON_PI:
            acts += [("Entrar por SSH", "ssh"), ("Ver el escritorio (Moonlight)", "moonlight")]
    return [(str(i + 1), label, action) for i, (label, action) in enumerate(acts)] + [("q", "Salir", "quit")]


def menu_lines(st: State) -> list[tuple[str, str]]:
    """(plain text, SGR code) per line; options carry their key as "[1] …"."""
    lines = [("SOBREMESA", "title"), ("", "")]
    if st.pending:
        verb = "Encendiendo" if st.pending == "on" else "Apagando"
        lines.append((f"● {verb}… {int(time.monotonic() - st.since)} s", "33"))
    elif st.on is None:
        lines.append(("Buscando el sobremesa…", "90"))
    elif st.on:
        mode = mode_text(st.info)
        lines.append(("● Encendido" + (f" · {mode}" if mode else ""), "32"))
    else:
        lines.append(("○ Apagado (o sin conexión)", "90"))
    lines.append(("", ""))
    lines += [(f"[{key}] {label}", "key") for key, label, _ in options(st)]
    extra = details(st.info) if st.on and not st.pending else []
    if extra:
        lines.append(("", ""))
        lines += [(line, "90") for line in extra]
    # Always there, so the menu doesn't move when a message comes and goes.
    lines += [("", ""), (st.message, "36")]
    return lines


def draw(lines: list[tuple[str, str]], cols: int, rows: int) -> str:
    cut = [(text if len(text) <= cols else text[:max(0, cols - 1)] + "…", style) for text, style in lines][:rows]
    left = (cols - max(len(text) for text, _ in cut)) // 2
    top = (rows - len(cut)) // 2
    out = ["\x1b[2J"]
    for i, (text, style) in enumerate(cut):
        x = (cols - len(text)) // 2 if style == "title" else left
        out.append(f"\x1b[{top + i + 1};{x + 1}H")
        if style == "title":
            out.append(f"\x1b[1m{text}\x1b[0m")
        elif style == "key":
            out.append(f"\x1b[1;35m{text[:3]}\x1b[0m{text[3:]}")
        elif text:
            out.append(f"\x1b[{style}m{text}\x1b[0m")
    return "".join(out)


def menu(st: State) -> str:
    """Shows the menu until it's closed. Returns what to do next, once the terminal is restored."""
    confirm_at = 0.0
    fd = sys.stdin.fileno()
    saved = termios.tcgetattr(fd)
    drawn = None
    try:
        tty.setcbreak(fd)
        sys.stdout.write("\x1b[?1049h\x1b[?25l")
        while True:
            now = time.monotonic()
            if confirm_at and now - confirm_at > 4:
                confirm_at, st.message = 0.0, ""
            if st.message and now - st.message_at > 10:
                st.message = ""
            size = shutil.get_terminal_size()
            lines = menu_lines(st)
            if (lines, size) != drawn:
                sys.stdout.write(draw(lines, size.columns, size.lines))
                sys.stdout.flush()
                drawn = (lines, size)
            if not select.select([fd], [], [], 0.25)[0]:
                continue
            key = os.read(fd, 32).decode(errors="ignore")
            if key in ("", "\x1b", "\x03"):
                return "quit"
            action = next((a for k, _, a in options(st) if k == key.lower()), "")
            if action != "off" and confirm_at:
                confirm_at, st.message = 0.0, ""
            if action in ("quit", "ssh", "status"):
                return action
            if action in ("on", "on pablo"):
                st.start("on", "pablo" if action == "on pablo" else "miguel")
            elif action == "off" and confirm_at:
                confirm_at = 0.0
                st.start("off")
            elif action == "off":
                confirm_at = now
                st.say("Pulsa 1 otra vez para apagar")
            elif action == "moonlight":
                st.say(moonlight(st))
    finally:
        sys.stdout.write("\x1b[?25h\x1b[?1049l")
        sys.stdout.flush()
        termios.tcsetattr(fd, termios.TCSADRAIN, saved)


def moonlight(st: State) -> str:
    if not st.sunshine:
        return "Moonlight aún no puede conectar: nadie ha iniciado sesión en el sobremesa"
    code, _, err = run(["open", "-n", "-a", "Moonlight", "--args", "stream", "desktop", "Desktop"])
    return "Abriendo Moonlight" if code == 0 else f"No se pudo abrir Moonlight: {last_line(err)}"


def main(argv: list[str]) -> int:
    if not argv:
        if not (sys.stdin.isatty() and sys.stdout.isatty()):
            return cmd_status()
        signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
        signal.signal(signal.SIGHUP, lambda *_: sys.exit(129))
        st = State()
        threading.Thread(target=st.poll, daemon=True).start()
        while (action := menu(st)) == "status":
            st.say(monitor())
        if action == "ssh":
            os.execvp("ssh", ["ssh", "desktop"])
        return 0
    if argv[0] == "on" and len(argv) <= 2 and (len(argv) == 1 or argv[1] in USERS):
        return cmd_on(argv[1] if len(argv) == 2 else "miguel")
    if argv == ["off"]:
        return cmd_off()
    if argv == ["status"]:
        return cmd_status()
    if argv[0] in ("-h", "--help", "help"):
        print(f"{Path(sys.argv[0]).name}: enciende y apaga el sobremesa. Sin nada más abre el menú.\n{USAGE}")
        return 0
    print(USAGE, file=sys.stderr)
    return 2


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except KeyboardInterrupt:
        sys.exit(130)
