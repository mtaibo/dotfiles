"""crc: Claude sessions that keep running with the terminal closed, in tmux and reachable from the phone."""

import json
import os
import re
import shlex
import signal
import subprocess
import sys
import threading
import time
from dataclasses import dataclass
from pathlib import Path

from tui import Message, Terminal, last_line, run

IS_MAC = sys.platform == "darwin"
PREFIX = "crc-"
USAGE = """uso: crc [start [opciones] | catch | close]

  (nada)   abre el menú
  start    nueva sesión en esta carpeta, para seguirla desde el móvil
  catch    recoge las sesiones que dejaste con /bg y las pasa a tmux
  close    cierra todas las de tmux (también crc --close)"""

if IS_MAC:
    # Over SSH there may be almost no PATH.
    os.environ["PATH"] = f"/etc/profiles/per-user/migueltaibo/bin:/run/current-system/sw/bin:/usr/bin:/bin:/usr/sbin:/sbin:{os.environ.get('PATH', '')}"

# Started from inside Claude Code, its variables would make the new session think it's a child.
ENV = {k: v for k, v in os.environ.items() if not k.startswith("CLAUDE") or k == "CLAUDE_CONFIG_DIR"}


def tmux(*args: str) -> tuple[int, str, str]:
    return run(["tmux", *args], env=ENV)


@dataclass
class Session:
    name: str
    cwd: str
    where: str  # "tmux", "background" or "terminal"
    ref: str = ""  # the tmux session, or the background session's id
    sid: str = ""
    pid: int = 0
    busy: bool = False


def parents() -> dict[int, int]:
    pairs = (line.split() for line in run(["ps", "-axo", "pid=,ppid="])[1].splitlines())
    return {int(p[0]): int(p[1]) for p in pairs if len(p) == 2}


def tmux_panes() -> dict[int, str]:
    """Process of each crc pane → its tmux session."""
    out = tmux("list-panes", "-a", "-F", "#{pane_pid} #{session_name}")[1]
    panes = (line.split(" ", 1) for line in out.splitlines())
    return {int(p[0]): p[1] for p in panes if len(p) == 2 and p[1].startswith(PREFIX)}


def transcript(sid: str) -> Path | None:
    base = Path(ENV.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude") / "projects"
    return max(base.glob(f"*/{sid}.jsonl"), key=lambda f: f.stat().st_mtime, default=None) if sid else None


def recent(sid: str) -> bool:
    """Whether a stopped session was in use in the last day; older ones are just history."""
    file = transcript(sid)
    return bool(file) and time.time() - file.stat().st_mtime < 86400


def model_of(sid: str) -> list[str]:
    """Options to go on with the model it was using: resuming goes back to the default one."""
    file = transcript(sid)
    used = re.findall(r'"model":"(claude-[\w.-]+)"', file.read_text(errors="replace")) if file else []
    return ["--model", used[-1]] if used else []


def sessions() -> list[Session] | None:
    """Everything Claude has open here, tmux first; None if Claude doesn't answer."""
    code, out, _ = run(["claude", "agents", "--json", "--all"], 30, ENV)
    try:
        listed = json.loads(out) if code == 0 else None
    except ValueError:
        listed = None
    if not isinstance(listed, list):
        return None
    tree, panes = parents(), tmux_panes()
    found, open_ids = [], set()
    for d in listed:
        if d.get("kind") != "interactive":
            continue
        pid = up = d.get("pid", 0)
        while up > 1 and up not in panes:
            up = tree.get(up, 0)
        s = Session(d.get("name") or "Sin nombre", d.get("cwd", ""), "tmux" if up in panes else "terminal", panes.get(up, ""), d.get("sessionId", ""), pid, d.get("status") == "busy")
        open_ids.add(s.sid)
        found.append(s)
    used = {s.ref for s in found}
    found += [Session("Esperando conexión", "", "tmux", ref) for ref in sorted(set(panes.values()) - used)]
    for d in listed:
        # One already moved to tmux stays in Claude's list as finished.
        if d.get("kind") == "background" and d.get("id") and d.get("sessionId") not in open_ids and (d.get("pid") or recent(d.get("sessionId", ""))):
            found.append(Session(d.get("name") or "Sin nombre", d.get("cwd", ""), "background", d["id"], d.get("sessionId", ""), d.get("pid") or 0, d.get("status") == "busy"))
    return sorted(found, key=lambda s: ("tmux", "background", "terminal").index(s.where))


# ── The Mac with the lid closed (assets/mac/mac.py) ─────────────────────────

def stay_awake() -> str:
    """Lets the Mac work with the lid closed and stops charging at 80 %. Returns what to tell."""
    if not IS_MAC:
        return ""
    run(["batt", "limit", "80"])
    code, _, err = run(["mac", "crc", "on"])
    return "ya puedes cerrar la tapa" if code == 0 else f"no cierres la tapa: {last_line(err) or 'mac ha fallado'}"


def release(ending: str = "") -> None:
    """With the last session gone the Mac may sleep again, unless it was asked for by hand."""
    if IS_MAC and not set(tmux_panes().values()) - {ending}:
        run(["mac", "crc", "off"])


# ── Sessions ────────────────────────────────────────────────────────────────

def launch(cmd: list[str], cwd: str) -> str:
    """Runs `cmd` in a new tmux session that tells crc when it ends. Returns its name."""
    name = f"{PREFIX}{int(time.time())}-{os.getpid()}"
    while tmux("has-session", "-t", f"={name}")[0] == 0:
        name += "x"
    script = f'"$@"; code=$?; {shlex.quote(os.path.realpath(sys.argv[0]))} ended "$TMUX_PANE"; exit $code'
    code, _, err = tmux("new-session", "-d", "-s", name, "-c", cwd, "--", "sh", "-c", script, "sh", *cmd,
                        ";", "set-option", "-t", name, "remain-on-exit", "on")
    if code:
        raise RuntimeError(last_line(err) or "tmux no arranca")
    return name


def is_dead(name: str) -> bool:
    code, out, _ = tmux("display-message", "-p", "-t", f"={name}:", "#{pane_dead}")
    return code != 0 or out.strip() == "1"


def screen_of(name: str) -> str:
    return tmux("capture-pane", "-p", "-J", "-t", f"={name}:")[1]


def discard(name: str) -> str:
    """Closes a session that failed to start; returns the last thing it said."""
    said = [line for line in screen_of(name).splitlines() if line.strip() and not line.startswith("Pane is dead")]
    tmux("kill-session", "-t", f"={name}")
    return said[-1].strip() if said else "se cerró al arrancar"


def settled(name: str) -> None:
    # From now on, closing Claude closes its tmux session too.
    tmux("set-option", "-t", f"={name}:", "remain-on-exit", "off")


YES_NO = re.compile(r"\[[yY]/[nN]\]|\([yY]/[nN]\)")
ENTER = re.compile(r"1\. *(Yes|Sí)|Trust .*\?|Do you trust|Press Enter to continue")


def start(args: list[str]) -> str:
    """`claude remote-control` in this folder, answering its first questions. Returns the error, if any."""
    try:
        name = launch(["claude", "remote-control", *args], os.getcwd())
    except RuntimeError as e:
        return str(e)
    answered = set()
    for _ in range(30):
        time.sleep(1)
        if is_dead(name):
            break
        screen = screen_of(name)
        if "Connected" in screen or "space to show QR" in screen:
            break
        asked = [line for line in screen.splitlines() if YES_NO.search(line) or ENTER.search(line)]
        prompt = re.sub(r"([])]) *[yYnN]? *$", r"\1", asked[-1]) if asked else ""
        if prompt and prompt not in answered:
            answered.add(prompt)
            tmux("send-keys", "-t", f"={name}:", *(["y"] if YES_NO.search(prompt) else []), "Enter")
    if is_dead(name):
        return f"Claude no ha arrancado: {discard(name)}"
    settled(name)
    return ""


def alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False


def catch(s: Session) -> str:
    """Moves a background session to tmux with Remote Control. Returns the error, if any."""
    if not os.path.isdir(s.cwd):
        return f"{s.name}: ya no existe {s.cwd}"
    if s.pid:
        code, out, err = run(["claude", "stop", s.ref], 30, ENV)
        if code:
            return f"{s.name}: {last_line(err) or last_line(out)}"
        for _ in range(40):
            if not alive(s.pid):
                break
            time.sleep(0.25)
        else:
            return f"{s.name}: no se detiene"
    try:
        name = launch(["claude", "--resume", s.sid, "--remote-control", s.name, *model_of(s.sid)], s.cwd)
    except RuntimeError as e:
        return f"{s.name}: {e}"
    for _ in range(12):
        time.sleep(0.5)
        if is_dead(name):
            return f"{s.name}: {discard(name)}"
    settled(name)
    return ""


def waiting(found: list[Session]) -> list[Session]:
    return [s for s in found if s.where == "background" and not s.busy]


def catch_all(found: list[Session]) -> str:
    """Moves every background session that isn't in the middle of something. Returns what to tell."""
    todo, busy = waiting(found), sum(s.where == "background" and s.busy for s in found)
    errors = [e for e in map(catch, todo) if e]
    done = len(todo) - len(errors)
    parts = [f"{done} {'sesión pasada' if done == 1 else 'sesiones pasadas'} a tmux"] if done else []
    if busy:
        parts.append(f"{busy} sigue{'n' if busy > 1 else ''} trabajando en segundo plano")
    parts += errors
    if not parts:
        return "No hay sesiones en segundo plano: escribe /bg en la que quieras dejar"
    awake = stay_awake() if done or busy else ""
    return " · ".join([*parts, awake] if awake else parts)


def close_all() -> str:
    names = sorted(set(tmux_panes().values()))
    for name in names:
        tmux("kill-session", "-t", f"={name}")
    if IS_MAC:
        run(["mac", "crc", "off"])
    if not names:
        return "No hay sesiones abiertas en tmux"
    return "1 sesión cerrada" if len(names) == 1 else f"{len(names)} sesiones cerradas"


def enter(s: Session) -> str:
    """Opens a session in this terminal until it's left. Returns the error, if any."""
    if s.where == "background":
        cmd = ["claude", "attach", s.ref]
    else:
        cmd = ["tmux", "switch-client" if os.environ.get("TMUX") else "attach-session", "-t", f"={s.ref}"]
    return "" if subprocess.run(cmd, env=ENV).returncode == 0 else f"No se pudo abrir {s.name}"


# ── Menu ────────────────────────────────────────────────────────────────────

class State:
    def __init__(self) -> None:
        self.found: list[Session] | None = None
        self.failed = False
        self.busy = ""
        self.message = Message()
        self.wakeup = threading.Event()

    def poll(self) -> None:
        while True:
            found = sessions()
            self.failed = found is None
            self.found = found if found is not None else self.found
            self.wakeup.wait(5)
            self.wakeup.clear()

    def do(self, label: str, job) -> None:
        self.busy = label

        def work() -> None:
            try:
                text = job()
            except Exception as e:
                text = f"No se pudo: {e}"
            self.found = sessions() or self.found
            self.message.say(text)
            self.busy = ""

        threading.Thread(target=work, daemon=True).start()


def short(path: str) -> str:
    home = os.path.expanduser("~")
    return "~" + path[len(home):] if path == home or path.startswith(home + "/") else path


def describe(s: Session) -> str:
    state = {"tmux": "en tmux", "background": "en segundo plano" if s.pid else "parada", "terminal": "en una terminal"}[s.where]
    parts = [s.name, short(s.cwd), state, "trabajando" if s.busy else ""]
    return " · ".join(p for p in parts if p)


def new_session() -> str:
    error = start([])
    if error:
        release()
        return error
    awake = stay_awake()
    return f"Sesión nueva en {short(os.getcwd())}" + (f" · {awake}" if awake else "")


def menu(st: State) -> Session | None:
    confirm = 0.0
    with Terminal() as term:
        while True:
            found = st.found or []
            reachable = [s for s in found if s.where != "terminal"][:9]
            lines = [("SESIONES DE CLAUDE", "title"), ("", "")]
            if st.found is None:
                lines.append(("Claude no responde" if st.failed else "Buscando sesiones…", "90"))
            elif not found:
                lines.append(("No hay ninguna abierta", "90"))
            lines += [(f"[{i + 1}] {describe(s)}", "key") for i, s in enumerate(reachable)]
            lines += [(f"    {describe(s)}", "90") for s in found if s.where == "terminal"]
            if any(s.where == "terminal" for s in found):
                lines.append(("    Escribe /bg dentro de una de estas para poder recogerla", "90"))
            lines.append(("", ""))
            if st.busy:
                lines.append((st.busy, "33"))
            else:
                if waiting(found):
                    lines.append((f"[r] Recoger las de segundo plano ({len(waiting(found))})", "key"))
                lines.append((f"[n] Nueva en {short(os.getcwd())}", "key"))
                if any(s.where == "tmux" for s in found):
                    lines.append(("[c] Cerrar todas las de tmux", "key"))
                lines.append(("[q] Salir", "key"))
            lines += [("", ""), st.message.line()]
            term.draw(lines)
            key = term.key()
            if key is None:
                continue
            if key == "q":
                return None
            if st.busy:
                continue
            if key.isdigit() and 1 <= int(key) <= len(reachable):
                return reachable[int(key) - 1]
            if key == "r" and waiting(found):
                st.do("Recogiendo…", lambda: catch_all(found))
            elif key == "n":
                st.do("Abriendo…", new_session)
            elif key == "c" and any(s.where == "tmux" for s in found):
                if time.monotonic() - confirm > 5:
                    confirm = time.monotonic()
                    st.message.say("Pulsa c otra vez para cerrarlas (las conversaciones se guardan)")
                else:
                    st.do("Cerrando…", close_all)


def main(argv: list[str]) -> int:
    interactive = sys.stdin.isatty() and sys.stdout.isatty()
    if not argv and interactive:
        signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
        signal.signal(signal.SIGHUP, lambda *_: sys.exit(129))
        st = State()
        threading.Thread(target=st.poll, daemon=True).start()
        while chosen := menu(st):
            st.message.say(enter(chosen))
            st.wakeup.set()
        return 0
    if argv in (["close"], ["--close"]):
        print(close_all())
        return 0
    if argv == ["catch"]:
        found = sessions()
        print("Claude no responde" if found is None else catch_all(found))
        return 1 if found is None else 0
    if len(argv) == 2 and argv[0] == "ended":
        # Its own pane is still there while this runs.
        release(tmux("display-message", "-p", "-t", argv[1], "#{session_name}")[1].strip())
        return 0
    if argv[:1] in (["-h"], ["--help"], ["help"]):
        print(USAGE)
        return 0
    # Without a terminal, or with only options, as it always worked.
    if not argv or argv[0] == "start" or argv[0].startswith("-"):
        error = start(argv[1:] if argv[:1] == ["start"] else argv)
        if error:
            release()
            print(error, file=sys.stderr)
            return 1
        awake = stay_awake()
        print("Sesión abierta en segundo plano" + (f": {awake}." if awake else "."))
        print("Para verla o cerrarla: crc")
        return 0
    print(USAGE, file=sys.stderr)
    return 2


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except KeyboardInterrupt:
        sys.exit(130)
