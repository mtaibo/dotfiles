"""crc: Claude sessions that keep running with the terminal closed, in tmux and reachable from the phone,
on this computer and on the others."""

import fcntl
import json
import os
import platform
import re
import shlex
import shutil
import signal
import subprocess
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from dataclasses import asdict, dataclass
from pathlib import Path

from cli import Spinner, accent, bold, dim, green, warn
from tui import Message, Terminal, card, fit, last_line, paint, run, ssh_open, ssh_options, width

IS_MAC = sys.platform == "darwin"
# Injected by tools/lib at build time.
ON_PI = "@onPi@" == "1"
PREFIX = "crc-"
USAGE = """uso: crc [start [opciones] | catch | close | watch]

  (nada)   abre el menú, con las sesiones de todos los equipos
  start    nueva sesión en esta carpeta, para seguirla desde el móvil
           (dentro, ctrl-q la deja abierta y vuelve aquí)
  catch    recoge en todos los equipos las sesiones que dejaste con /bg y las pasa a tmux
  close    cierra todas las de tmux de este equipo (también crc --close)
  watch    lo que corre solo en cada equipo: recoge lo que dejas con /bg y,
           en el Mac, lo mantiene despierto mientras alguna trabaja"""

NAMES = {"desktop": "Sobremesa", "macbook": "Mac", "tphome": "Raspberry"}
HERE = "macbook" if IS_MAC else "tphome" if ON_PI else platform.node().split(".")[0]
_USER_BIN = "/etc/profiles/per-user/migueltaibo/bin"


@dataclass
class Device:
    key: str
    address: str
    program: str

    @property
    def name(self) -> str:
        return NAMES[self.key]

    @property
    def host(self) -> str:
        return f"migueltaibo@{self.address}"


# Over Tailscale. The Pi's key can list, pick up and close what the others have, not open it.
OTHERS = [d for d in (
    Device("desktop", "100.72.243.69", f"{_USER_BIN}/crc-remote"),
    Device("macbook", "100.102.130.49", f"{_USER_BIN}/crc-remote"),
    Device("tphome", "100.117.91.125", "/home/migueltaibo/.nix-profile/bin/crc-remote"),
) if d.key != HERE]

# Over SSH there may be almost no PATH.
# Nix's first: the Pi also has Debian's older tmux, which can't talk to the running server.
os.environ["PATH"] = ":".join([_USER_BIN, os.path.expanduser("~/.nix-profile/bin"), "/run/current-system/sw/bin", os.environ.get("PATH", ""), "/usr/bin", "/bin", "/usr/sbin", "/sbin"])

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
    asking: bool = False  # Claude waits for an answer
    device: str = HERE


def parents() -> dict[int, int]:
    pairs = (line.split() for line in run(["ps", "-axo", "pid=,ppid="])[1].splitlines())
    return {int(p[0]): int(p[1]) for p in pairs if len(p) == 2}


def tmux_panes() -> dict[int, str]:
    """Process of each crc pane → its tmux session."""
    out = tmux("list-panes", "-a", "-F", "#{pane_pid} #{session_name}")[1]
    panes = (line.split(" ", 1) for line in out.splitlines())
    return {int(p[0]): p[1] for p in panes if len(p) == 2 and p[1].startswith(PREFIX)}


CONFIG = Path(ENV.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude")


def has_messages(file: Path) -> bool:
    """/bg leaves a file under the new id with only notes about the session: Claude can't resume that."""
    try:
        with file.open(errors="replace") as lines:
            return any('"type":"user"' in line or '"type":"assistant"' in line for line in lines)
    except OSError:
        return False


def transcript(sid: str) -> Path | None:
    files = [f for f in (CONFIG / "projects").glob(f"*/{sid}.jsonl") if has_messages(f)] if sid else []
    return max(files, key=lambda f: f.stat().st_mtime, default=None)


def job_of(ref: str) -> dict:
    """What Claude keeps about a background session."""
    try:
        job = json.loads((CONFIG / "jobs" / ref / "state.json").read_text())
    except (OSError, ValueError):
        return {}
    return job if isinstance(job, dict) else {}


def saved_as(ref: str, sid: str) -> str:
    """The conversation a background session can be resumed from, "" if there's none. /bg gives
    it a new id, but until its next message everything is still under the one it had."""
    if transcript(sid):
        return sid
    job = job_of(ref)
    return next((job[k] for k in ("resumeSessionId", "movedFromSessionId") if isinstance(job.get(k), str) and transcript(job[k])), "")


def recent(sid: str) -> bool:
    """Whether a stopped session was in use in the last day; older ones are just history."""
    file = transcript(sid)
    return bool(file) and time.time() - file.stat().st_mtime < 86400


# Every session crc opens or brings back runs in auto mode (Miguel, 2026-12-29).
AUTO = ["--permission-mode", "auto"]


def options_of(ref: str, sid: str) -> list[str]:
    """Options to go on with the same model and effort, in auto mode: resuming goes back to the default ones."""
    flags = job_of(ref).get("respawnFlags")
    flags = [str(f) for f in flags] if isinstance(flags, list) else []
    kept = [part for name, value in zip(flags, flags[1:]) if name in ("--model", "--effort") for part in (name, value)]
    file = transcript(sid)
    if "--model" not in kept and file:
        used = re.findall(r'"model":"(claude-[\w.-]+)"', file.read_text(errors="replace"))
        kept += ["--model", used[-1]] if used else []
    return kept + AUTO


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
        s = Session(d.get("name") or "Sin nombre", d.get("cwd", ""), "tmux" if up in panes else "terminal", panes.get(up, ""), d.get("sessionId", ""), pid, d.get("status") == "busy", d.get("status") == "waiting")
        open_ids.add(s.sid)
        found.append(s)
    used = {s.ref for s in found}
    for ref in sorted(set(panes.values()) - used):
        title = tmux("display-message", "-p", "-t", f"={ref}:", "#{@crc-title}")[1].strip()
        found.append(Session(title or "Esperando respuesta", "", "tmux", ref, asking=True))
    for d in listed:
        if d.get("kind") != "background" or not d.get("id") or d.get("sessionId") in open_ids:
            continue
        saved = saved_as(d["id"], d.get("sessionId", ""))
        # One already moved to tmux stays in Claude's list as finished.
        if d.get("pid") or (saved not in open_ids and recent(saved)):
            found.append(Session(d.get("name") or "Sin nombre", d.get("cwd", ""), "background", d["id"], d.get("sessionId", ""), d.get("pid") or 0, d.get("status") == "busy", d.get("status") == "waiting"))
    return sorted(found, key=lambda s: ("tmux", "background", "terminal").index(s.where))


# ── The other computers ─────────────────────────────────────────────────────

def clean(text: object) -> str:
    return "".join(c for c in str(text) if c.isprintable())


def call(device: Device, *args: str, timeout: float = 40) -> tuple[int, str, str]:
    """`crc-remote` on another computer. The Pi's forced command there takes "sessions" plus the same words."""
    words = " ".join(["sessions", *(args if args != ("list",) else ())] if ON_PI else [device.program, *args])
    code, out, err = run(["ssh", *ssh_options(), device.host, words], timeout)
    return code, out, "haz update ahí" if code in (2, 127) else "sin conexión" if code == 255 else err


def can_open(s: "Session") -> bool:
    # Opening a session is as good as a shell, and the Pi doesn't get one.
    return s.device == HERE or not ON_PI


def ask(device: Device) -> tuple[list[Session], str]:
    """The sessions of another computer, and what's wrong with it, if anything."""
    code, out, _ = call(device, "list")
    if code == 255:
        return [], "sin conexión"
    try:
        listed = json.loads(out) if code == 0 else None
    except ValueError:
        listed = None
    if not isinstance(listed, list):
        return [], "Claude no responde" if code == 3 else "haz update ahí"
    found = []
    for d in listed:
        ref = clean(d.get("ref", ""))
        if REF.fullmatch(ref) or d.get("where") == "terminal":
            found.append(Session(clean(d.get("name", "")), clean(d.get("cwd", "")), clean(d.get("where", "")), ref, pid=int(d.get("pid") or 0), busy=d.get("busy") is True, asking=d.get("asking") is True, device=device.key))
    return found, ""


REF = re.compile(r"\w[\w-]*")
FOLDER = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_.-]{0,79}")


def remote(args: list[str]) -> int:
    """`crc-remote`: what the other computers ask of this one."""
    if args == ["list"]:
        found = sessions()
        if found is None:
            return 3
        home = os.path.expanduser("~")
        # Homes differ between macOS and Linux.
        print(json.dumps([{**asdict(s), "cwd": "~" + s.cwd[len(home):] if (s.cwd + "/").startswith(home + "/") else s.cwd} for s in found]))
        return 0
    if args in (["catch"], ["catch", "auto"]):
        found = sessions()
        # "auto": what crc picks up by itself, not the stopped ones.
        print("Claude no responde" if found is None else catch_all(idle(found) if args[1:] else found))
        return 0
    if args == ["folders"]:
        print(json.dumps(list(folders())))
        return 0
    if len(args) == 2 and args[0] == "new":
        folder = folders().get(args[1])
        error = start([], str(folder), args[1]) if folder else "Esa carpeta no está entre tus proyectos"
        if error:
            release()
            print(error)
            return 1
        awake = stay_awake()
        print(f"{args[1]}: abierta, síguela en la app de Claude" + (f" · {awake}" if awake else ""))
        return 0
    if len(args) >= 3 and args[0] == "rename" and REF.fullmatch(args[1]):
        s = next((x for x in sessions() or [] if x.ref == args[1]), None)
        print(rename(s, " ".join(args[2:])) if s else "Esa sesión ya no está")
        return 0
    if len(args) == 2 and args[0] in ("open", "close") and REF.fullmatch(args[1]):
        s = Session(args[1], "", "tmux" if args[1].startswith(PREFIX) else "background", args[1])
        if args[0] == "open":
            return 0 if enter(s)[0] else 1
        said = close(s)
        print(said)
        return 0 if said.endswith(": cerrada") else 1
    print("usage: crc-remote list | folders | catch [auto] | new <folder> | open <session> | close <session> | rename <session> <name>", file=sys.stderr)
    return 2


def catch_everywhere(found: list[Session]) -> str:
    """Moves the background sessions of every computer to tmux. Returns what to tell."""
    said = []
    mine = [s for s in found if s.device == HERE]
    if any(s.where == "background" for s in mine):
        said.append(catch_all(mine))
    for device in OTHERS:
        if any(s.device == device.key and s.where == "background" for s in found):
            code, out, err = call(device, "catch", timeout=180)
            said.append(f"{device.name}: {clean(last_line(out) or last_line(err) or 'no responde')}")
    return " · ".join(said) or "No hay sesiones en segundo plano: escribe /bg en la que quieras dejar"


def ask_all() -> tuple[list[Session], dict[str, str]]:
    with ThreadPoolExecutor(len(OTHERS)) as pool:
        answers = list(pool.map(ask, OTHERS))
    return [s for found, _ in answers for s in found], {d.key: wrong for d, (_, wrong) in zip(OTHERS, answers)}


# ── The Mac with the lid closed (tools/mac/mac.py) ─────────────────────────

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

BAR, BAR_TEXT, BAR_DIM = "#1f4e79", "#ffffff", "#a8d1ff"


def keyboard() -> None:
    """Keys for Claude in tmux, and ctrl-q to leave a crc session running. Shift+Enter comes from
    kitty as Esc+Enter (modules/home/terminal/kitty.nix)."""
    tmux("set-option", "-s", "extended-keys", "on")
    tmux("set-option", "-s", "extended-keys-format", "csi-u")
    # Claude asks for it, to know when its terminal is in front.
    tmux("set-option", "-g", "focus-events", "on")
    # Asking kitty for extended keys (2.18.0) broke Shift+Tab: back to tmux's own list.
    if "extkeys" in tmux("show-options", "-s", "terminal-features")[1]:
        tmux("set-option", "-su", "terminal-features")
    tmux("bind-key", "-n", "C-q", "if-shell", "-F", f"#{{m:{PREFIX}*,#{{session_name}}}}", "detach-client", "send-keys C-q")


def look(name: str, cwd: str, title: str) -> None:
    """A blue bar under Claude, one line apart: what it's about, where, and how to leave."""
    # Claude names the conversation in the pane's title, after its own status mark.
    # Until it has one, the title is the computer's name or just "Claude Code".
    about = "#{?#{||:#{||:#{==:#{pane_title},#{host}},#{==:#{pane_title},#{host_short}}},#{m:*Claude Code,#{pane_title}}},#{@crc-title},#{s/^[^ ]+ //:pane_title}}"
    where = f"{NAMES.get(HERE, HERE)} · {short(cwd)}".replace("#", "##")
    bar = (f"#[fill={BAR},bg={BAR},fg={BAR_TEXT},bold]  ✻ #[nobold]#{{=/60/…:{about}}}"
           f"#[align=right,fg={BAR_DIM}]{where}   #[fg={BAR_TEXT},bold]ctrl-q#[nobold,fg={BAR_DIM}] salir  ")
    for option, value in (("status", "2"), ("status-position", "bottom"), ("status-style", "bg=default,fg=default"),
                          ("status-format[0]", ""), ("status-format[1]", bar), ("@crc-title", title),
                          ("message-style", f"bg={BAR} fg={BAR_TEXT}"), ("mode-style", f"bg={BAR} fg={BAR_TEXT}")):
        tmux("set-option", "-t", f"={name}:", option, value)


def launch(cmd: list[str], cwd: str, title: str = "") -> str:
    """Runs `cmd` under `crc pane` in a new tmux session. Returns its name."""
    name = f"{PREFIX}{int(time.time())}-{os.getpid()}"
    while tmux("has-session", "-t", f"={name}")[0] == 0:
        name += "x"
    script = f'exec {shlex.quote(os.path.realpath(sys.argv[0]))} pane "$@"'
    code, _, err = tmux("new-session", "-d", "-s", name, "-c", cwd, "--", "sh", "-c", script, "sh", *cmd,
                        ";", "set-option", "-t", name, "remain-on-exit", "on")
    if code:
        raise RuntimeError(last_line(err) or "tmux no arranca")
    keyboard()
    # Claude doesn't list a session until its first questions are answered: the title stands in.
    look(name, cwd, title or "Sesión nueva")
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


TRUST = re.compile(r"\s*(❯)?\s*(?:\d\.\s*)?Yes, I trust this folder\s*")
ASKING = re.compile(r"enter to confirm", re.I)


def asks(screen: str) -> bool:
    """Whether Claude shows a question. Only its last line counts: the conversation above may say the same."""
    return bool(ASKING.search(last_line(screen)))


def trust(name: str, screen: str) -> bool:
    """Says yes to "do you trust this folder?", one key per call. Returns whether it was being asked.
    In the home folder Claude asks every time, and "No, exit" comes selected."""
    option = next((m for m in map(TRUST.fullmatch, screen.splitlines()) if m), None)
    if not option or not asks(screen):
        return False
    tmux("send-keys", "-t", f"={name}:", "Enter" if option[1] else "Down")
    return True


def folders() -> dict[str, Path]:
    """Where TPDot may start a session: his projects and the dotfiles, by name."""
    home = Path.home()
    projects = sorted((d for w in ("Workspace", "workspace") for d in home.glob(f"{w}/*") if d.is_dir()), key=lambda d: d.name.lower())
    dotfiles = [d for d in (home / "Dotfiles", home / "dotfiles") if d.is_dir()][:1]
    # On the Mac both spellings are the same folder.
    return {d.name: d for d in [*dotfiles, *projects] if FOLDER.fullmatch(d.name)}


def ready(name: str) -> tuple[str, bool, bool]:
    """Waits up to 30 s for Claude in tmux to have Remote Control on, saying yes to trusting the folder.
    Returns (why it closed, if it did; whether it asks something; whether it's connected)."""
    for _ in range(60):
        time.sleep(0.5)
        if is_dead(name):
            return discard(name), False, False
        screen = screen_of(name)
        if trust(name, screen):
            continue
        asking, connected = asks(screen), "remote-control is active" in screen
        if asking or connected:
            settled(name)
            return "", asking, connected
    settled(name)
    return "", False, False


def start(args: list[str], cwd: str = "", title: str = "") -> str:
    """A normal Claude session with Remote Control, in tmux in this folder: open it from crc to use it
    here, and from the phone. Returns the error, if any."""
    try:
        name = launch(["claude", *args, *([] if "--permission-mode" in args else AUTO), "--remote-control", *([title] if title else [])], cwd or os.getcwd(), title or "Sesión nueva")
    except RuntimeError as e:
        return str(e)
    died, asking, connected = ready(name)
    if died:
        return f"Claude no ha arrancado: {died}"
    if asking:
        return "Claude te hace una pregunta: ábrela con crc"
    return "" if connected else "Claude ha arrancado, pero no termina de conectarse: míralo con crc"


def alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False


def take_over(s: Session) -> tuple[str, str]:
    """Stops a background session so that it goes on somewhere else. Returns the conversation to
    resume ("" if it can't) and what's wrong."""
    if not os.path.isdir(s.cwd):
        return "", f"ya no existe {s.cwd}"
    # Nothing is stopped until it's certain that it can go on.
    saved = saved_as(s.ref, s.sid)
    if not saved:
        return "", "Claude aún no la ha guardado, sigue en segundo plano"
    if any(x.sid == saved and x.where != "background" for x in sessions() or []):
        return "", "ya está abierta en otra terminal"
    if s.pid:
        code, out, err = run(["claude", "stop", s.ref], 30, ENV)
        if code:
            return "", last_line(err) or last_line(out) or "no se detiene"
        for _ in range(40):
            if not alive(s.pid):
                break
            time.sleep(0.25)
        else:
            return "", "no se detiene"
        # Stopping may be what makes Claude save it under its own id.
        saved = saved_as(s.ref, s.sid) or saved
    return saved, ""


CACHE = Path.home() / ".cache" / "crc"


@contextmanager
def one_at_a_time():
    """The menu, `crc watch` and a crc pane may go for the same session at once."""
    CACHE.mkdir(parents=True, exist_ok=True)
    with (CACHE / "catch.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def catch(s: Session) -> tuple[str, str]:
    """Moves a background session to tmux with Remote Control. Returns its tmux session ("" if it
    didn't) and what to tell."""
    with one_at_a_time():
        # Someone else may have moved it while this waited.
        fresh = next((x for x in sessions() or [] if x.where == "background" and x.ref == s.ref), None)
        if not fresh or (s.pid and not fresh.pid) or fresh.busy:
            return "", ""
        return moved(fresh)


def moved(s: Session) -> tuple[str, str]:
    saved, wrong = take_over(s)
    if not saved:
        return "", f"{s.name}: {wrong}"
    try:
        name = launch(["claude", "--resume", saved, "--remote-control", s.name, *options_of(s.ref, saved)], s.cwd, s.name)
    except RuntimeError as e:
        return "", restore(s, str(e))
    died, asking, connected = ready(name)
    if died:
        return "", restore(s, died)
    if saved != s.sid:
        # Its entry would look like another session to pick up.
        run(["claude", "rm", s.ref], 30, ENV)
    if asking:
        return name, f"{s.name} te hace una pregunta: ábrela"
    return name, "" if connected else f"{s.name}: el móvil aún no se ha conectado"


def restore(s: Session, why: str) -> str:
    """Puts a background session back as it was."""
    if s.pid:
        run(["claude", "respawn", s.ref], 30, ENV)
    return f"{s.name}: {why}"


def waiting(found: list[Session]) -> list[Session]:
    # One just left with /bg from a crc pane is going back there by itself.
    return [s for s in found if s.where == "background" and not s.busy and not (s.device == HERE and (RETURNING / s.ref).exists())]


def idle(found: list[Session]) -> list[Session]:
    """The background sessions crc picks up by itself: running and not in the middle of something.
    Stopped ones only with `r`, they may have been stopped on purpose."""
    return [s for s in waiting(found) if s.pid and not s.asking]


def catch_all(found: list[Session], awake: bool = True) -> str:
    """Moves every background session that isn't in the middle of something. Returns what to tell."""
    todo, busy = waiting(found), sum(s.where == "background" and s.busy for s in found)
    results = [catch(s) for s in todo]
    done = sum(bool(name) for name, _ in results)
    parts = [f"{done} {'sesión pasada' if done == 1 else 'sesiones pasadas'} a tmux"] if done else []
    if busy:
        parts.append(f"{busy} sigue{'n' if busy > 1 else ''} trabajando en segundo plano")
    parts += [text for _, text in results if text]
    if not parts:
        return "No hay sesiones en segundo plano: escribe /bg en la que quieras dejar"
    said = stay_awake() if awake and (done or busy) else ""
    return " · ".join([*parts, said] if said else parts)


def forget(sids: set[str]) -> None:
    """Takes closed sessions off Claude's background list, or they'd be picked up again. `claude --resume` keeps them."""
    time.sleep(1)  # until Claude notices they're gone
    for s in sessions() or []:
        if s.where == "background" and s.sid in sids:
            run(["claude", "rm", s.ref], 30, ENV)


def close_all() -> str:
    names = sorted(set(tmux_panes().values()))
    gone = {s.sid for s in sessions() or [] if s.where == "tmux" and s.sid}
    for name in names:
        tmux("kill-session", "-t", f"={name}")
    if gone:
        forget(gone)
    if IS_MAC:
        run(["mac", "crc", "off"])
    if not names:
        return "No hay sesiones abiertas en tmux"
    return "1 sesión cerrada" if len(names) == 1 else f"{len(names)} sesiones cerradas"


def close(s: Session) -> str:
    """Closes one session, wherever it is; its conversation is kept. Returns what to tell."""
    if s.device != HERE:
        device = next(d for d in OTHERS if d.key == s.device)
        code, out, err = call(device, "close", s.ref, timeout=60)
        # What it says goes to stdout; stderr may only carry SSH's own warnings.
        err = "" if out else err
    elif s.where == "tmux":
        gone = {x.sid for x in sessions() or [] if x.ref == s.ref}
        code, out, err = tmux("kill-session", "-t", f"={s.ref}")
        if code == 0:
            forget(gone)
        release()
    else:
        run(["claude", "stop", s.ref], 30, ENV)
        code, out, err = run(["claude", "rm", s.ref], 30, ENV)
    return f"{s.name}: cerrada" if code == 0 else f"{s.name}: {clean(last_line(err) or last_line(out) or 'no se pudo cerrar')}"


SENT_AWAY = re.compile(r"backgrounded · (\w[\w-]*)")
# The background sessions a crc pane is taking back. Not in tmux: its server goes away with its last session.
RETURNING = Path.home() / ".cache" / "crc" / "returning"


def background(ref: str) -> Session | None:
    return next((x for x in sessions() or [] if x.where == "background" and x.ref == ref), None)


def pane(cmd: list[str]) -> int:
    """What runs in a crc pane: Claude, and after /bg Claude again with the same conversation, in
    the same place, so the terminal never sees it go. /exit closes the pane."""
    me = os.environ.get("TMUX_PANE", "")
    name = tmux("display-message", "-p", "-t", me, "#{session_name}")[1].strip()
    # ctrl-c and ctrl-z are for Claude; a handler, unlike ignoring them, doesn't reach it.
    for sig in (signal.SIGINT, signal.SIGQUIT, signal.SIGTSTP):
        signal.signal(sig, lambda *_: None)
    code = 0
    while cmd:
        code = subprocess.run(cmd, env=ENV).returncode
        # After /bg Claude's last words name the background session it became.
        away = SENT_AWAY.findall(tmux("capture-pane", "-p", "-J", "-t", me)[1]) if me else []
        cmd = come_back(away[-1], name) if away else []
    # With the last session gone the Mac may sleep again.
    release(name)
    return code


def come_back(ref: str, name: str) -> list[str]:
    """Takes a background session just left with /bg back into this pane. Returns the command that
    goes on with it, [] if it can't (it stays in the background then)."""
    RETURNING.mkdir(parents=True, exist_ok=True)
    mark = RETURNING / ref
    mark.touch()
    try:
        sys.stdout.write("\x1b[2J\x1b[H\n")
        print(f"  {bold(accent('CRC'))}  {dim('/bg aquí no hace falta: ctrl-q la deja abierta')}\n")
        spin = Spinner("Volviendo a la conversación…", 2).start()
        s = None
        for _ in range(20):
            s = background(ref)
            if s and s.pid:
                break
            time.sleep(0.5)
        if not s or not s.pid:
            spin.finish(False, "No la encuentro en segundo plano: búscala con crc")
            time.sleep(4)
            return []
        if s.busy or s.asking:
            # Moving it now would cut what it's doing: it comes back here once it's done.
            spin.finish(True, "Sigue trabajando en segundo plano")
            print(f"\n  {dim('Vuelve aquí en cuanto acabe; ctrl-q para salir mientras tanto.')}\n")
            spin = Spinner("Trabajando…").start()
            while s and s.pid and (s.busy or s.asking):
                time.sleep(2)
                found = sessions()
                # Claude not answering for a moment isn't the session going away.
                if found is not None:
                    s = next((x for x in found if x.where == "background" and x.ref == ref), None)
            if not s or not s.pid:
                spin.finish(False, "Ya no está en segundo plano: búscala con crc")
                time.sleep(4)
                return []
            spin.finish(True, "Ha terminado")
            spin = Spinner("Volviendo a la conversación…", 2).start()
        options = options_of(s.ref, saved_as(s.ref, s.sid))
        with one_at_a_time():
            saved, wrong = take_over(s)
        if not saved:
            spin.finish(False, f"{wrong[:1].upper()}{wrong[1:]}")
            time.sleep(4)
            return []
        if saved != s.sid:
            # Its entry would look like another session to pick up.
            run(["claude", "rm", s.ref], 30, ENV)
        tmux("set-option", "-t", f"={name}:", "@crc-title", s.name)
        spin.finish(True, s.name)
        return ["claude", "--resume", saved, "--remote-control", s.name, *options]
    finally:
        mark.unlink(missing_ok=True)


def enter(s: Session) -> tuple[bool, str]:
    """Opens a session in this terminal: /exit closes it, /bg (or ctrl-b d) leaves it running with
    Remote Control. Returns whether it opened and what to tell."""
    if s.device != HERE:
        device = next(d for d in OTHERS if d.key == s.device)
        code, cut = ssh_open(device.host, f"{device.program} open {s.ref}")
        if cut:
            return False, f"Se ha cortado la conexión con {device.name}"
        return code == 0, "" if code == 0 else f"No se pudo abrir {s.name} en {device.name}"
    ref, said = s.ref, ""
    if s.where == "background":
        # What another computer asks for comes with only the id.
        s = next((x for x in sessions() or [] if x.where == "background" and x.ref == s.ref), s)
        if s.busy or s.asking or not s.cwd:
            # Moving it would cut what it's doing: Claude's own view, ctrl-z to come back.
            ok = subprocess.run(["claude", "attach", s.ref], env=ENV).returncode == 0
            return ok, "" if ok else f"No se pudo abrir {s.name}"
        ref, said = catch(s)
        if not ref:
            return False, said
        stay_awake()
    inside = bool(os.environ.get("TMUX"))
    cmd = ["tmux", "switch-client" if inside else "attach-session", "-t", f"={ref}"]
    if subprocess.run(cmd, env=ENV).returncode != 0:
        return False, said or f"No se pudo abrir {s.name}"
    if not inside:
        # tmux leaves "[detached (from session …)]" behind.
        sys.stdout.write("\x1b[1A\x1b[2K")
        sys.stdout.flush()
    return True, said


# ── On its own: `crc watch` ──────────────────────────────────────────────────

# The lid mode's state, kept by `mac` (tools/mac/mac.py), and what its guard last stopped it for.
MAC_STATE = Path.home() / ".local" / "state" / "mac" / "awake"
MAC_REPORT = Path("/var/run/mac-guard.json")
# Shows the notifications with an icon of their own (modules/home/darwin/swift-apps.nix).
NOTIFIER = Path.home() / "Applications" / "CRC.app" / "Contents" / "MacOS" / "CRC"
# Idle for this long, the Mac may sleep again: time to answer from the phone between two tasks.
GRACE = 10 * 60
# The mode lasts 8 h: asked for again this often while there's work.
RENEW = 30 * 60
# Just started, the guard may not be running yet: it only counts as a failure after these many.
FAILURES = 4
# Longer than the guard takes to stop the mode for heat.
SETTLE = 180


def watch() -> int:
    """Runs on every computer (systemd, launchd): picks up what's left with /bg once it isn't working,
    and on the Mac keeps the lid mode on while any session works, and off again when they're done."""
    tried: set[str] = set()
    lid = Lid() if IS_MAC else None
    while True:
        found = sessions()
        if found is not None:
            for s in idle(found):
                if s.ref in tried:
                    continue
                name, said = catch(s)
                if not name and said:
                    # Once each: if it can't, `r` is still there.
                    tried.add(s.ref)
                if name or said:
                    print(said or f"{s.name}: pasada a tmux", flush=True)
            if lid:
                lid.follow(found)
        time.sleep(15)


def notify(title: str, text: str, sound: bool = True) -> None:
    """A macOS notification, which takes the place of the last one. It isn't waited for: the first time,
    macOS asks whether to allow them."""
    try:
        subprocess.Popen([NOTIFIER, title, text, *(["sound"] if sound else [])], stdin=subprocess.DEVNULL)
    except OSError as e:
        print(f"notificación: {e}", flush=True)


def read_json(path: Path) -> dict:
    try:
        data = json.loads(path.read_text())
    except (OSError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}


def lid_mode() -> str:
    """Who turned the lid mode on ("crc" or "miguel"), "" while it's off."""
    state = read_json(MAC_STATE)
    return state.get("by") or "miguel" if state.get("until", 0) > time.time() else ""


def since_boot(path: Path) -> bool:
    m = re.search(r"sec = (\d+)", run(["/usr/sbin/sysctl", "-n", "kern.boottime"])[1])
    try:
        return bool(m) and path.stat().st_mtime > int(m.group(1))
    except OSError:
        return False


class Lid:
    """Keeps the lid mode on while there's work, and tells each time closing the lid becomes safe or stops being so."""

    def __init__(self) -> None:
        self.worked = time.time()
        self.renewed = 0.0  # when the mode was last turned on, 0 while it's off
        self.failures = 0
        self.stopped = False  # by the guard
        # What Miguel was last told. After an update it goes on from where it was.
        self.told = lid_mode() == "crc" and since_boot(MAC_STATE)

    def follow(self, found: list[Session]) -> None:
        if any(s.busy for s in found):
            self.worked = time.time()
            self.keep_on()
        elif time.time() - self.worked > GRACE:
            self.let_go()

    def keep_on(self) -> None:
        now = time.time()
        if self.renewed and not lid_mode():
            report = read_json(MAC_REPORT)
            if self.told and report.get("reason_at", 0) > self.renewed:
                # Too hot or low on battery.
                notify("No cierres la tapa", sentence(report.get("reason", "")))
                self.stopped = True
            self.told = False
        if now - self.renewed > RENEW:
            code, _, err = run(["mac", "crc", "on"], 30)
            if code:
                self.failures += 1
                why = last_line(err) or "mac ha fallado"
                if self.failures == FAILURES:
                    print(f"mac crc on: {why}", flush=True)
                    notify("No cierres la tapa", sentence(why))
                    self.told = False
                return
            if not self.renewed:
                print("Mac despierto: hay sesiones trabajando", flush=True)
            self.renewed, self.failures = now, 0
        # After the guard stops it, the mode has to last before saying it's safe again.
        if not self.told and lid_mode() and not (self.stopped and now - self.renewed < SETTLE):
            notify("Puedes cerrar la tapa", "Claude sigue trabajando")
            self.told, self.stopped = True, False

    def let_go(self) -> None:
        # Only what crc turned on: what Miguel asks for by hand stays his.
        if lid_mode() == "crc":
            if self.told:
                # Before: with the lid closed it sleeps right away.
                notify("Claude ha terminado", "El Mac ya puede dormir", sound=False)
            run(["mac", "crc", "off"], 30)
            print("Mac en reposo normal: ninguna sesión trabaja", flush=True)
        self.renewed, self.failures, self.stopped, self.told = 0.0, 0, False, False


def sentence(text: str) -> str:
    return text[:1].upper() + text[1:]


NAME = re.compile(r"[\w][\w .-]{0,59}")


def rename(s: Session, name: str) -> str:
    """Gives a session another name, the same one Claude and the app show. Returns what to tell."""
    name = " ".join(name.split())
    if not NAME.fullmatch(name):
        return "Usa letras, números, espacios, puntos y guiones (hasta 60)"
    if s.device != HERE:
        device = next(d for d in OTHERS if d.key == s.device)
        code, out, err = call(device, "rename", s.ref, *name.split(), timeout=30)
        return clean(last_line(out) or last_line(err) or "no responde")
    if s.where != "tmux" or not s.sid:
        return f"{s.name}: ábrela con enter y renómbrala con /rename"
    if s.busy:
        return f"{s.name} está trabajando: renómbrala cuando acabe"
    screen = [line for line in screen_of(s.ref).splitlines() if line.startswith("❯")]
    if s.asking or not screen or screen[-1].strip() != "❯":
        return f"{s.name} tiene algo a medias: renómbrala desde dentro con /rename"
    tmux("send-keys", "-t", f"={s.ref}:", "-l", f"/rename {name}")
    time.sleep(0.5)
    tmux("send-keys", "-t", f"={s.ref}:", "Enter")
    tmux("set-option", "-t", f"={s.ref}:", "@crc-title", name)
    return f"Ahora se llama {name}"


# ── Menu ────────────────────────────────────────────────────────────────────

CLAUDE = "38;2;217;119;87"
SELECTED = "\x1b[48;5;237m"


class State:
    def __init__(self) -> None:
        self.mine: list[Session] | None = None
        self.theirs: list[Session] = []
        self.wrong: dict[str, str] = {d.key: "conectando…" for d in OTHERS}
        self.failed = False
        self.chosen: Session | None = None
        self.busy = ""
        self.message = Message()
        self.wakeup = threading.Event()
        self.inside = False  # a session is open in this terminal
        self.naming: str | None = None  # the new name being typed
        self.quitting = False
        self.tried: set[tuple[str, str]] = set()
        self.lock = threading.Lock()

    def poll(self) -> None:
        while True:
            found = sessions()
            self.failed = found is None
            self.mine = found if found is not None else self.mine
            self.pick_up()
            self.wakeup.wait(5)
            self.wakeup.clear()

    def poll_others(self) -> None:
        while True:
            self.theirs, self.wrong = ask_all()
            self.pick_up()
            time.sleep(8)

    def pick_up(self) -> None:
        """Moves to tmux, by itself, what was left with /bg on any computer. Once per session: if it
        can't, `r` is still there."""
        with self.lock:
            if self.busy or self.inside or self.quitting:
                return
            todo = [s for s in idle(self.found) if (s.device, s.ref) not in self.tried]
            if not todo:
                return
            self.tried |= {(s.device, s.ref) for s in todo}
            mine = [s for s in todo if s.device == HERE]
            others = [d for d in OTHERS if any(s.device == d.key for s in todo)]

            def job() -> str:
                said = [catch_all(mine)] if mine else []
                for device in others:
                    code, out, err = call(device, "catch", "auto", timeout=180)
                    said.append(f"{device.name}: {clean(last_line(out) or last_line(err) or 'no responde')}")
                return " · ".join(said)

            self.do("Recogiendo lo que dejaste con /bg…", job)

    @property
    def found(self) -> list[Session]:
        return (self.mine or []) + self.theirs

    def do(self, label: str, job) -> None:
        self.busy = label

        def work() -> None:
            try:
                text = job()
            except Exception as e:
                text = f"No se pudo: {e}"
            self.mine = sessions() or self.mine
            self.theirs, self.wrong = ask_all()
            self.message.say(text)
            self.busy = ""

        threading.Thread(target=work, daemon=True).start()


def short(path: str) -> str:
    home = os.path.expanduser("~")
    return "~" + path[len(home):] if path == home or path.startswith(home + "/") else path


def state_of(s: Session) -> tuple[str, str]:
    """(what it's doing, its colour)"""
    if s.busy:
        return "● trabajando", "32"
    if s.asking and s.where != "terminal":
        return "● te pregunta", "33"
    if s.where == "background":
        return ("● segundo plano", "33") if s.pid else ("○ parada", "33")
    return "○ en terminal" if s.where == "terminal" else "○ en espera", "90"


def same(a: Session | None, b: Session) -> bool:
    return a is not None and (a.device, a.ref, a.sid) == (b.device, b.ref, b.sid)


def rows_of(found: list[Session], numbers: dict[int, str], chosen: Session | None, w: int) -> list[str]:
    """One aligned row per session: number, name, folder and state; the chosen one stands out."""
    state_w = max(width(state_of(s)[0]) for s in found)
    # Nothing to press here, no column for the numbers.
    number_w = 5 if any(id(s) in numbers for s in found) else 0
    room = w - number_w - state_w - 2
    name_w = min(max(width(s.name) for s in found), room)
    path_w = room - name_w - 2
    out = []
    for s in found:
        state, colour = state_of(s)
        number = numbers.get(id(s), "")
        name = fit(s.name, name_w)
        path = fit(short(s.cwd), path_w) if path_w >= 8 else " " * (room - name_w - 2)
        on = same(chosen, s)
        mark = paint("1;35", fit(f"{'❯' if on else ' '} {number}", number_w)) if number_w else ""
        name = paint("1", name) if on else paint("90", name) if s.where == "terminal" else name
        row = f"{mark}{name}  {paint('37' if on else '90', path)}  {paint(colour, fit(state, state_w))}"
        out.append(SELECTED + row.replace("\x1b[0m", "\x1b[0m" + SELECTED) + "\x1b[0m" if on else row)
    return out


def view(st: "State", cols: int) -> tuple[list[tuple[str, str]], list[Session], list[Session]]:
    """The menu's lines, the sessions that can be chosen (the first nine by number too) and the ones to pick up."""
    w = max(30, min(cols - 2, 76))
    found = st.found
    reachable = [s for s in found if s.where != "terminal"]
    pending = waiting(found)
    numbers = {id(s): str(i + 1) for i, s in enumerate(reachable[:9])}
    numbers |= {id(s): "" for s in reachable[9:]}
    chosen = next((s for s in reachable if same(st.chosen, s)), reachable[0] if reachable else None)
    st.chosen = chosen

    working = sum(s.busy for s in found)
    count = f"{len(found)} {'sesión' if len(found) == 1 else 'sesiones'}" if found else ""
    count = " · ".join(p for p in (count, f"{working} trabajando" if working else "") if p)
    title = f"{paint(CLAUDE, '✻')} {paint('1', 'CRC')}  {paint('90', 'sesiones de Claude')}"
    if width(title) + width(count) + 4 > w:
        count = str(len(found) or "")
    lines = [f" {title}{' ' * max(1, w - 2 - width(title) - width(count))}{paint('90', count)} ", ""]

    quiet = []
    for key in [HERE, *(d.key for d in OTHERS)]:
        name, theirs = NAMES.get(key, key), [s for s in found if s.device == key]
        if key == HERE:
            wrong = "Claude no responde" if st.failed else "buscando…" if st.mine is None else ""
        else:
            wrong = st.wrong.get(key, "")
        if theirs:
            lines += [*card(name, wrong or ("este equipo" if key == HERE else ""), rows_of(theirs, numbers, chosen, w - 4), w), ""]
        else:
            quiet.append((name, wrong or "sin sesiones", "33" if "update" in wrong or "responde" in wrong else "90"))
    size = max((width(name) for name, _, _ in quiet), default=0)
    lines += [f"  {paint('90', '○')} {fit(name, size)}  {paint(colour, text)}" for name, text, colour in quiet]
    if any(s.where == "terminal" for s in found):
        lines += ["", "  " + paint("90", fit("Escribe /bg dentro de las que están en una terminal", w - 4).rstrip())]
    elif not all(map(can_open, found)):
        lines += ["", "  " + paint("90", fit("Las de otros equipos se cierran desde aquí, pero no se abren", w - 4).rstrip())]
    lines.append("")

    if st.busy:
        lines.append("  " + paint("33", st.busy))
    elif st.naming is not None:
        typed = fit(st.naming, min(width(st.naming), w - 38))
        lines.append(f"  {paint('1', 'Nombre:')} {typed}{paint('1;35', '▏')}   {paint('1;35', 'enter')} guardar   {paint('1;35', 'esc')} cancelar")
    else:
        keys = [("↑↓", "elegir"), *([("enter", "abrir"), ("e", "renombrar")] if can_open(chosen) else []), ("x", "cerrar")] if chosen else []
        if pending:
            keys.append(("r", f"recoger {len(pending)}"))
        keys.append(("n", f"nueva en {os.path.basename(short(os.getcwd())) or '/'}"))
        if any(s.where == "tmux" and s.device == HERE for s in found):
            keys.append(("c", "cerrar todas las de aquí"))
        row = ""
        for key, label in [*keys, ("q", "salir")]:
            item = f"{paint('1;35', key)} {fit(label, min(width(label), w - 6))}"
            if row and width(row) + 3 + width(item) > w - 2:
                lines.append(row)
                row = ""
            row += ("   " if row else "  ") + item
        lines.append(row)
    said = st.message.line()[0]
    lines += ["", "  " + paint("36", fit(said, w - 4).rstrip()) if said else ""]
    # Same width everywhere, so the menu doesn't move sideways.
    return [(line + " " * (w - width(line)) if line else "", "raw") for line in lines], reachable, pending


def new_session() -> str:
    error = start([])
    if error:
        release()
        return error
    awake = stay_awake()
    return f"Sesión nueva en {short(os.getcwd())}" + (f" · {awake}" if awake else "")


def menu(st: State) -> Session | None:
    asked, asked_at = "", 0.0
    with Terminal() as term:
        while True:
            found = st.found
            lines, reachable, pending = view(st, shutil.get_terminal_size().columns)
            in_tmux = any(s.where == "tmux" and s.device == HERE for s in found)
            if st.quitting and not st.busy:
                return None
            term.draw(lines)
            if st.naming is not None:
                typed = term.read()
                if typed is None:
                    continue
                if typed in ("\x1b", "\x03"):
                    st.naming = None
                elif typed in ("\r", "\n"):
                    name, st.naming, chosen = st.naming, None, st.chosen
                    if name.strip() and chosen:
                        st.do("Renombrando…", lambda: rename(chosen, name))
                elif typed in ("\x7f", "\x08"):
                    st.naming = st.naming[:-1]
                elif not typed.startswith("\x1b"):
                    st.naming = (st.naming + "".join(c for c in typed if c.isprintable()))[:60]
                continue
            key = term.key()
            if key is None:
                continue
            if key == "q":
                if not st.busy:
                    return None
                # Leaving halfway could leave a session stopped.
                st.quitting = True
                st.message.say("Sales en cuanto termine")
            if st.busy:
                continue
            chosen = st.chosen
            if key.isdigit() and 1 <= int(key) <= min(9, len(reachable)):
                st.chosen = chosen = reachable[int(key) - 1]
                key = "\n"
            # Held down, several arrows arrive together.
            move = sum(key.count(k) for k in ("\x1b[b", "\x1bob", "j")) - sum(key.count(k) for k in ("\x1b[a", "\x1boa", "k"))
            if move and chosen:
                at = next(i for i, s in enumerate(reachable) if same(chosen, s))
                st.chosen = reachable[max(0, min(len(reachable) - 1, at + move))]
                continue
            if key in ("\r", "\n") and chosen:
                if can_open(chosen):
                    return chosen
                st.message.say("Desde aquí no se abre: síguela en la app de Claude")
            if key not in ("x", "c"):
                asked = ""
            sure = asked == f"{key} {chosen and chosen.ref}" and time.monotonic() - asked_at < 5
            if key in ("x", "c"):
                asked, asked_at = "" if sure else f"{key} {chosen and chosen.ref}", time.monotonic()
            if key == "x" and chosen:
                together = sum(s.ref == chosen.ref and s.device == chosen.device for s in found)
                if sure:
                    st.do("Cerrando…", lambda: close(chosen))
                elif together > 1:
                    st.message.say(f"Pulsa x otra vez: comparte tmux con otras {together - 1} y se cierran todas")
                else:
                    st.message.say(f"Pulsa x otra vez para {'cortar lo que está haciendo y ' if chosen.busy else ''}cerrar {chosen.name}")
            elif key == "r" and pending:
                st.do("Recogiendo…", lambda: catch_everywhere(found))
            elif key == "n":
                st.do("Abriendo…", new_session)
            elif key == "e" and chosen and can_open(chosen):
                st.naming = chosen.name if chosen.name not in ("Sin nombre", "Esperando respuesta") else ""
            elif key == "c" and in_tmux:
                if sure:
                    st.do("Cerrando…", close_all)
                else:
                    st.message.say("Pulsa c otra vez para cerrarlas todas (las conversaciones se guardan)")


def start_here(args: list[str]) -> int:
    """`crc start`, told like `update` tells its steps."""
    print(f"\n  {bold(accent('CRC'))}  {NAMES.get(HERE, HERE)}  {dim(short(os.getcwd()))}\n")
    spin = Spinner("Abriendo Claude con Remote Control…", 3.5).start()
    error = start(args)
    if error:
        release()
        spin.finish(False, error)
        print()
        return 1
    spin.finish(True, "Sesión abierta, también en la app de Claude")
    awake = stay_awake()
    if awake:
        print(f"  {green('✓') if awake.startswith('ya') else warn('!')} {awake[:1].upper()}{awake[1:]}")
    print(f"\n  {green('›')} {accent('crc')} {dim('para entrar en ella; dentro, ctrl-q vuelve aquí')}\n")
    return 0


def main(argv: list[str]) -> int:
    interactive = sys.stdin.isatty() and sys.stdout.isatty()
    if not argv and interactive:
        signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
        signal.signal(signal.SIGHUP, lambda *_: sys.exit(129))
        st = State()
        threading.Thread(target=st.poll, daemon=True).start()
        threading.Thread(target=st.poll_others, daemon=True).start()
        while chosen := menu(st):
            with st.lock:
                st.inside = True
            while st.busy:  # what started just before the key
                time.sleep(0.1)
            st.message.say(enter(chosen)[1])
            st.inside = False
            st.wakeup.set()
        # Without waiting for the other computers' answers still on their way.
        sys.stdout.flush()
        os._exit(0)
    if argv in (["close"], ["--close"]):
        print(close_all())
        return 0
    if argv == ["catch"]:
        found = sessions()
        print("Claude no responde" if found is None else catch_everywhere(found + ask_all()[0]))
        return 1 if found is None else 0
    if argv[:1] == ["remote"]:
        return remote(argv[1:])
    if argv == ["watch"]:
        return watch()
    if argv[:1] == ["pane"] and argv[1:]:
        return pane(argv[1:])
    if argv[:1] in (["-h"], ["--help"], ["help"]):
        print(USAGE)
        return 0
    # Without a terminal, or with only options, as it always worked.
    if not argv or argv[0] == "start" or argv[0].startswith("-"):
        return start_here(argv[1:] if argv[:1] == ["start"] else argv)
    print(USAGE, file=sys.stderr)
    return 2


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except KeyboardInterrupt:
        sys.exit(130)
