"""desktop: turns the NixOS desktop on and off and switches its mode, with a small menu."""

import getpass
import json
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

from activity import Use
from cli import Spinner, accent, bold, dim, green, warn
from tui import fmt_duration, last_line, run

# Injected by tools/desktop at build time: "mac", "pi" or "desktop".
WHERE = "@where@"
ON_PI, ON_DESKTOP = WHERE == "pi", WHERE == "desktop"

HOST = "100.72.243.69"
SSH_PORT, SUNSHINE_PORT = 22, 47989
WAKE_LIMIT, SESSION_LIMIT, OFF_LIMIT = 180, 40, 90
USAGE = "uso: desktop [on [miguel|pablo] | off [-y] | status | chrome | change [local|remoto]]"
USERS = {"miguel": "Miguel", "migueltaibo": "Miguel", "pablo": "Pablo", "pablotaibo": "Pablo"}

MODES = {"local": "local", "normal": "local", "remoto": "remote", "remote": "remote", "ssh": "remote"}
MODE_USER = Path("/run/remote-play/user")  # who the remote mode is for; missing in local mode
BOOT_TIME = Path(os.environ.get("XDG_STATE_HOME", os.path.expanduser("~/.local/state"))) / "desktop" / "boot-seconds"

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


def control(action: str) -> tuple[int, str, str]:
    if ON_DESKTOP:
        return run(["desktop-control", action])
    if ON_PI:
        return run([*PI_SSH, action])
    return run([*MAC_SSH, f"/run/current-system/sw/bin/desktop-control {action}"])


def read_info() -> dict[str, str]:
    """What the desktop says about itself; empty if it doesn't answer or lacks desktop-control."""
    code, out, _ = control("info")
    return dict(line.split("=", 1) for line in out.splitlines() if "=" in line) if code == 0 else {}


def monitor() -> str:
    """Opens the desktop's own `status` here until it's closed. Returns the error, if any."""
    if ON_DESKTOP:
        return "" if subprocess.run(["status"]).returncode == 0 else "No se pudo abrir el monitor"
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


def wake(user: str) -> str:
    """Sends the Wake-on-LAN packet through the Pi. Returns the error, if any."""
    if ON_PI:
        code, _, err = run([os.path.expanduser(WOL), "desktop", user])
    else:
        code, _, err = run(["ssh", *SSH_OPTS, "tphome", f"{WOL} desktop {shlex.quote(user)}"])
    return "" if code == 0 else f"No se pudo encender: {last_line(err) or 'la Raspberry no responde'}"


def power_off() -> str:
    if ON_DESKTOP:
        code, _, err = run(["systemctl", "poweroff"])
    else:
        code, _, err = control("off") if ON_PI else run([*MAC_SSH, "systemctl", "poweroff"])
    # The connection may drop before the answer arrives.
    if code == 0 or "closed by remote host" in err:
        return ""
    return f"No se pudo apagar: {last_line(err) or 'el sobremesa no responde'}"


def mode_text(info: dict[str, str]) -> str:
    mode, _, user = info.get("mode", "").partition(" ")
    if mode == "remote":
        return f"modo remoto ({USERS.get(user, user)})"
    return "modo local" if mode == "local" else ""


def uses(info: dict[str, str]) -> list[str]:
    out = []
    if info.get("game") == "1" and "activity" not in info:
        out.append("GTA VI")
    if info.get("stream") == "1":
        out.append("Moonlight")
    ssh = int(info.get("ssh", "0") or 0)
    if ssh:
        out.append("SSH" if ssh == 1 else f"SSH ×{ssh}")
    if info.get("claude") == "1":
        out.append("Claude")
    return out


def activity(info: dict[str, str]) -> list[Use]:
    """Who is on the desktop and what they're doing; empty if it's outdated."""
    try:
        return [Use(**use) for use in json.loads(info.get("activity") or "[]")]
    except (ValueError, TypeError):
        return []


def doing(use: Use) -> str:
    """"Pablo está jugando a GTA VI" and the like."""
    if use.game:
        return f"{use.name} está jugando a {use.game}"
    if not use.active:
        return f"{use.name} tiene la sesión en segundo plano"
    return f"{use.name} tiene la sesión {'bloqueada' if use.locked else 'abierta'}"


def in_the_way(info: dict[str, str]) -> list[str]:
    """What turning it off would cut: any game, and the other person's session."""
    me = getpass.getuser() if ON_DESKTOP else "migueltaibo"
    return [doing(use) for use in activity(info) if use.game or (use.session and use.user != me)]


def details(info: dict[str, str]) -> list[str]:
    if not info:
        return []
    out = []
    if info.get("uptime", "").isdigit():
        out.append(f"Encendido desde hace {fmt_duration(int(info['uptime']))}")
    user = info.get("user", "")
    people = activity(info)
    if user not in USERS:
        out.append("En la pantalla de inicio de sesión")
    elif not people:
        out.append(f"Sesión: {USERS[user]}")
    for use in people:
        out.append(doing(use) + (f" desde hace {fmt_duration(use.seconds)}" if use.game else ""))
        if use.programs:
            out.append(f"  con {', '.join(use.programs)}")
    using = uses(info)
    if using:
        out.append(f"En uso: {', '.join(using)}")
    elif not people:
        out.append("Nadie lo está usando")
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


def header(what: str) -> None:
    print(f"\n  {bold('Sobremesa')}  {dim(what)}\n")


def ok(text: str) -> None:
    print(f"  {green('✓')} {text}")


def fail(text: str) -> int:
    sys.stdout.flush()
    print(f"  {warn('!')} {text}\n", file=sys.stderr)
    return 1


def hint(text: str) -> None:
    print(f"\n  {accent('›')} {text}\n")


def confirm(question: str) -> bool:
    return input(f"\n  {question} {dim('[s/N]')} ").strip().lower() in ("s", "si", "sí", "y", "yes")


def cmd_chrome() -> int:
    """Opens Chrome on the desktop's own screen, for Claude and Antigravity to drive."""
    header("abrir Chrome")
    if not is_on():
        return fail(f"Está apagado (o sin conexión): enciéndelo con {bold('desktop on')}")
    code, out, err = control("chrome")
    if code != 0:
        return fail(f"No se pudo abrir: {last_line(err) or 'el sobremesa no responde'}")
    ok("Ya estaba abierto" if "already" in out else "Chrome abierto en la pantalla del sobremesa")
    hint(f"En Claude, {bold('/chrome')} lo conecta. Para tocarlo tú, entra con Moonlight")
    return 0


def boot_seconds() -> float:
    """What it took to start last time, for the bar."""
    try:
        return min(max(float(BOOT_TIME.read_text(encoding="utf-8")), 5), WAKE_LIMIT)
    except (OSError, ValueError):
        return 35


def session_ready() -> tuple[bool, dict[str, str]]:
    """Whether someone's session is open and Moonlight can connect, and what the desktop says."""
    info = read_info()
    # An outdated desktop doesn't say whether Moonlight is ready.
    return info.get("user") in USERS and info.get("moonlight", "1") == "1", info


def cmd_on(user: str) -> int:
    header("encender")
    if is_on():
        mode = mode_text(read_info())
        ok("Ya está encendido" + (f" {dim(f'· {mode}')}" if mode else ""))
        print()
        return 0

    step = Spinner("Enviando la señal").start()
    error = wake(user)
    step.finish(not error, error or "Señal enviada")
    if error:
        print()
        return 1

    step = Spinner("Arrancando", boot_seconds()).start()
    start = time.monotonic()
    while not (on := is_on()) and time.monotonic() - start < WAKE_LIMIT:
        time.sleep(1)
    took = step.finish(on, "Encendido" if on else "No responde tras 3 min")
    if not on:
        print()
        return 1
    try:
        BOOT_TIME.parent.mkdir(parents=True, exist_ok=True)
        BOOT_TIME.write_text(f"{took:.0f}\n", encoding="utf-8")
    except OSError:
        pass

    step = Spinner("Abriendo la sesión").start()
    start = time.monotonic()
    while not (ready := session_ready())[0] and time.monotonic() - start < SESSION_LIMIT:
        time.sleep(1)
    done, info = ready
    step.finish(done, f"Sesión de {USERS[info['user']]} abierta" if done else "La sesión tarda, pero SSH ya funciona")
    hint(f"Entra con Moonlight o con {bold('ssh desktop')}" if not ON_PI else "Ya puedes entrar con Moonlight o por SSH")
    return 0


def cmd_off(sure: bool = False) -> int:
    header("apagar")
    if not is_on():
        ok("Ya está apagado (o sin conexión)")
        print()
        return 0
    cut = [] if sure else in_the_way(read_info())
    if cut:
        for line in cut:
            print(f"  {warn('!')} {line}")
        if not sys.stdin.isatty():
            return fail("No se apaga: añade -y para apagarlo igualmente")
        if not confirm("¿Apagarlo igualmente?"):
            print()
            return 1
        print()
    step = Spinner("Apagando").start()
    error = power_off()
    if error:
        step.finish(False, error)
        print()
        return 1
    if ON_DESKTOP:
        step.finish(True, "Apagándose")
        print()
        return 0
    start, misses = time.monotonic(), 0
    # One lost answer over mobile data doesn't mean it's off.
    while misses < 2 and time.monotonic() - start < OFF_LIMIT:
        misses = 0 if is_on() else misses + 1
        time.sleep(1)
    step.finish(misses >= 2, "Apagado" if misses >= 2 else "Sigue encendido: puede que algo le impida apagarse")
    print()
    return 0 if misses >= 2 else 1


def current_mode() -> str:
    """The user the remote mode is for, or "" in local mode."""
    try:
        return MODE_USER.read_text(encoding="utf-8").strip()
    except OSError:
        return ""


def step_units(label: str, done: str, *commands: list[str]) -> str:
    """Runs systemctl commands as one step. Returns the error, if any."""
    step = Spinner(label).start()
    for command in commands:
        code, _, err = run(["systemctl", *command], timeout=40)
        if code != 0:
            step.finish(False, f"{label}: ha fallado")
            return last_line(err) or f"systemctl {' '.join(command)}"
    step.finish(True, done)
    return ""


def set_mode(value: str) -> list[str]:
    return ["--no-ask-password", "start", f"remote-play-mode@{value}.service"]


def to_remote(user: str) -> str:
    error = step_units("Preparando el modo remoto", "Modo remoto activado, luces apagadas", set_mode(user))
    if error:
        return error
    error = step_units("Cambiando la pantalla", "Pantalla, teclado y ratón apagados", ["--user", "restart", "remote-play-session.service"])
    if error:
        run(["systemctl", *set_mode("local")])
        run(["systemctl", "--user", "start", "remote-play-local.service"])
        return f"{error}\n    Se queda en modo local"
    return step_units("Reiniciando Sunshine", "Moonlight listo", ["--user", "restart", "sunshine.service"])


def to_local() -> str:
    # The screen first: if the monitor doesn't come back, the remote mode stays as it was.
    error = step_units("Encendiendo la pantalla", "Pantalla, teclado y ratón encendidos", ["--user", "start", "remote-play-local.service"])
    if error:
        return f"{error}\n    Sigue en modo remoto: ¿está encendido el monitor?"
    return step_units("Quitando el modo remoto", "Modo local activado, luces encendidas", set_mode("local"), ["--user", "stop", "remote-play-session.service"]) \
        or step_units("Reiniciando Sunshine", "Moonlight listo", ["--user", "restart", "sunshine.service"])


def cmd_change(target: str, sure: bool) -> int:
    if not ON_DESKTOP:
        header("cambiar de modo")
        return fail("Solo funciona en el propio sobremesa" + (f": entra antes con {bold('ssh desktop')}" if WHERE == "mac" else ""))
    user, me = current_mode(), getpass.getuser()
    now = "remote" if user else "local"
    target = target or ("local" if user else "remote")
    names = {"local": "local", "remote": "remoto"}
    header(f"modo {names[now]} → modo {names[target]}" if target != now else "cambiar de modo")
    if target == now:
        ok(f"Ya está en modo {names[now]}")
        print()
        return 0
    if user and user != me:
        return fail(f"El modo remoto es de {USERS.get(user, user)}: solo se puede cambiar desde su sesión")
    if run(["systemctl", "--user", "is-active", "graphical-session.target"])[0] != 0:
        return fail("No tienes la sesión abierta en el sobremesa: inicia sesión antes")

    warnings = []
    if read_info().get("stream") == "1":
        warnings.append("Moonlight se desconectará: vuelve a entrar")
    if target == "remote":
        warnings += [
            "La pantalla, las luces, el teclado y el ratón se apagan",
            "Solo se podrá usar por SSH o Moonlight",
            f"Se vuelve con {bold('desktop change')} por SSH",
            "Si nadie lo usa en 30 min, se apaga solo",
        ]
    if warnings and not sure:
        for line in warnings:
            print(f"  {warn('!')} {line}")
        if not sys.stdin.isatty():
            return fail("Añade -y para confirmarlo")
        if not confirm("¿Seguir?"):
            print()
            return 1
        print()

    # Left half done if the connection drops in the middle otherwise.
    signal.signal(signal.SIGHUP, signal.SIG_IGN)
    error = to_remote(me) if target == "remote" else to_local()
    if error:
        return fail(error)
    print()
    return 0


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
        if ON_DESKTOP:
            acts.append(("Pasar a modo local" if current_mode() else "Pasar a modo remoto", "change"))
        elif not ON_PI:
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
            if action in ("quit", "ssh", "status", "change"):
                return action
            if action in ("on", "on pablo"):
                st.start("on", "pablo" if action == "on pablo" else "miguel")
            elif action == "off" and confirm_at:
                confirm_at = 0.0
                st.start("off")
            elif action == "off":
                confirm_at = now
                cut = in_the_way(st.info)
                st.say(f"{cut[0]}: pulsa 1 otra vez para apagar" if cut else "Pulsa 1 otra vez para apagar")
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
        if action == "change":
            return cmd_change("", False)
        return 0
    if argv[0] == "on" and len(argv) <= 2 and (len(argv) == 1 or argv[1] in USERS):
        return cmd_on(argv[1] if len(argv) == 2 else "miguel")
    if argv in (["off"], ["off", "-y"]):
        return cmd_off(len(argv) == 2)
    if argv == ["status"]:
        return cmd_status()
    if argv == ["chrome"]:
        return cmd_chrome()
    if argv[0] == "change":
        rest = [a for a in argv[1:] if a not in ("-y", "--yes")]
        if len(rest) <= 1 and all(a in MODES for a in rest):
            return cmd_change(MODES[rest[0]] if rest else "", len(rest) < len(argv) - 1)
    if argv[0] in ("-h", "--help", "help"):
        print(f"{Path(sys.argv[0]).name}: enciende, apaga y cambia de modo el sobremesa. Sin nada más abre el menú.\n{USAGE}")
        return 0
    print(USAGE, file=sys.stderr)
    return 2


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except KeyboardInterrupt:
        print()
        sys.exit(130)
