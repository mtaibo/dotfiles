"""goto: SSH to the other computers without remembering addresses or keys."""

import atexit
import base64
import hashlib
import json
import os
import platform
import re
import shlex
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from pathlib import Path

from cli import Spinner, accent, bold, dim, green, warn
from tui import Line, Message, Terminal, fit, last_line, paint, run, ssh_open

IS_MAC = sys.platform == "darwin"
# Injected by tools/lib at build time.
ON_PI = "@onPi@" == "1"
USER = "migueltaibo"
SSH_DIR = Path.home() / ".ssh"
REPO = Path.home() / ("Dotfiles" if IS_MAC else "dotfiles")
ALLOWED = "assets/ssh/authorized_keys"  # they can enter every computer
CONTROL = "assets/ssh/control_keys"  # the Pi's, only to control the desktop and the Mac
DOT = "assets/ssh/tpdot_keys"  # TPDot's, only for dot-bridge on every computer
PI_ADDRESS = "100.117.91.125"
USAGE = """uso: goto [desktop | mac | pi] [comando]

  (nada)   abre el menú, con los equipos y si se puede entrar
  desktop  entra en ese equipo por SSH (también mac o pi)
  claves   enseña qué claves entran en tus equipos y las gestiona:
             goto claves añadir [nombre]   la de un móvil u otro aparato
             goto claves quitar [nombre]   deja de entrar en todos
             goto claves renovar           cambia la de este equipo
             goto claves aplicar           hace update donde falte"""


@dataclass
class Device:
    key: str
    name: str
    the: str  # with its article, for sentences
    host: str  # its name in Tailscale
    address: str
    lan: str = ""  # only where sshd also listens at home
    aliases: list[str] = field(default_factory=list)


DEVICES = [
    Device("desktop", "Sobremesa", "el sobremesa", "desktop", "100.72.243.69", aliases=["pc", "sobremesa"]),
    Device("mac", "Mac", "el Mac", "macbook", "100.102.130.49", aliases=["macbook"]),
    Device("pi", "Raspberry", "la Raspberry", "tphome", PI_ADDRESS, "192.168.1.160", ["raspberry", "rpi", "tphome"]),
]
HERE = "mac" if IS_MAC else "pi" if ON_PI else platform.node().split(".")[0]

OK, OFF, NO_KEY, DENIED, CHANGED = "ok", "off", "no-key", "denied", "changed"
STATES = {
    OK: ("32", "●", "listo"),
    OFF: ("90", "○", "apagado o sin conexión"),
    NO_KEY: ("33", "●", "falta la clave de este equipo"),
    DENIED: ("33", "●", "no conoce la clave de este equipo"),
    CHANGED: ("33", "●", "su identidad ha cambiado"),
}


# Addresses


def tailscale() -> dict:
    program = shutil.which("tailscale") or "/Applications/Tailscale.app/Contents/MacOS/Tailscale"
    code, out, _ = run([program, "status", "--json"], timeout=5)
    try:
        return json.loads(out) if code == 0 or out else {}
    except ValueError:
        return {}


def tailscale_addresses(status: dict) -> dict[str, str]:
    """Current IPv4 of each computer of his in the tailnet."""
    out = {}
    for peer in (status.get("Peer") or {}).values():
        name = (peer.get("DNSName") or "").split(".")[0]
        ips = [ip for ip in peer.get("TailscaleIPs") or [] if ":" not in ip]
        if name and ips:
            out[name] = ips[0]
    return out


def answers(address: str) -> bool:
    try:
        with socket.create_connection((address, 22), timeout=3):
            return True
    except OSError:
        return False


def find(device: Device, known: dict[str, str]) -> str:
    """The address that answers now, Tailscale's first. "" if none does."""
    options = list(dict.fromkeys(a for a in (known.get(device.host, ""), device.address, device.lan) if a))
    with ThreadPoolExecutor(len(options)) as pool:
        up = list(pool.map(answers, options))
    return next((a for a, on in zip(options, up) if on), "")


# Keys


def is_private_key(path: Path) -> bool:
    try:
        with path.open("rb") as f:
            return b"PRIVATE KEY-----" in f.readline(100)
    except OSError:
        return False


def keys_for(device: Device | None) -> list[Path]:
    """This computer's keys that open a terminal on `device`."""
    try:
        found = sorted(p for p in SSH_DIR.iterdir() if p.is_file() and p.suffix != ".new" and is_private_key(p))
    except OSError:
        return []
    if ON_PI:
        # Its usual key is only allowed to control the others (desktop-control, mac control).
        found = [p for p in found if p.name != "tphome"]
    names = [own_key().name, "tphome", "id_ed25519"]
    found.sort(key=lambda p: names.index(p.name) if p.name in names else len(names))
    return found[:5]  # sshd gives up after six


def own_key() -> Path:
    """The key `goto claves` creates and authorises. The other commands use tphome too."""
    return SSH_DIR / ("goto" if ON_PI else "tphome")


def agent_has_keys() -> bool:
    return bool(os.environ.get("SSH_AUTH_SOCK")) and run(["ssh-add", "-l"], timeout=5)[0] == 0


def ssh_options(device: Device) -> list[str]:
    # On the Pi, also the keys of a forwarded agent (the phone's, for example).
    only = "no" if ON_PI else "yes"
    out = ["-o", "ConnectTimeout=6", "-o", f"IdentitiesOnly={only}", "-o", "StrictHostKeyChecking=accept-new"]
    for key in keys_for(device):
        out += ["-i", str(key)]
    return out


def probe(device: Device, address: str, only: Path | None = None) -> str:
    """Whether this computer's keys, or `only` that one, open `device`, without asking for anything."""
    if not address:
        return OFF
    if not only and not keys_for(device) and not (ON_PI and agent_has_keys()):
        return NO_KEY
    options = ssh_options(device) if not only else ["-F", "none", "-o", "IdentitiesOnly=yes", "-o", "ConnectTimeout=6", "-i", str(only)]
    code, _, err = run(["ssh", "-v", "-o", "BatchMode=yes", *options, f"{USER}@{address}", "true"], timeout=15)
    # A key with a passphrase can't be used here, but the server already says it knows it.
    if code == 0 or "Server accepts key" in err:
        return OK
    if "IDENTIFICATION HAS CHANGED" in err or "Host key verification failed" in err:
        return CHANGED
    return DENIED if "Permission denied" in err or "Too many authentication failures" in err else OFF


# Plain output


def header(what: str) -> None:
    print(f"\n  {bold('Goto')}  {dim(what)}\n")


def ok(text: str) -> None:
    print(f"  {green('✓')} {text}")


def problem(text: str) -> None:
    print(f"  {warn('!')} {text}")


def hint(text: str) -> None:
    print(f"  {accent('›')} {text}")


def ask(question: str) -> bool:
    if not sys.stdin.isatty():
        return False
    try:
        return input(f"\n  {question} {dim('[s/N]')} ").strip().lower() in ("s", "si", "sí", "y", "yes")
    except EOFError:
        return False


def explain(device: Device, state: str, address: str) -> None:
    """What to do about a computer that can't be entered."""
    if state == OFF:
        problem(f"{device.name}: no responde")
        status = tailscale().get("BackendState", "")
        if status and status != "Running":
            hint("Tailscale está apagado en este equipo: enciéndelo")
        elif device.key == "mac":
            hint(f"Si está dormido, ábrelo; {bold('mac on')} evita que se duerma al cerrar la tapa")
    elif state == CHANGED:
        problem(f"{device.name}: su identidad no es la de siempre")
        hint(f"Si lo has reinstalado: {bold(f'ssh-keygen -R {address}')}")
        hint("Si no, no entres: podría no ser él")
    else:
        problem(f"{device.name}: {STATES[state][2]}")
        hint(f"Arréglalo con {bold('goto claves')}")


def cmd_connect(device: Device, command: list[str]) -> int:
    if device.key == HERE:
        header(device.name)
        ok(f"Ya estás en {device.the}\n")
        return 0
    address = find(device, tailscale_addresses(tailscale()))
    if not address and device.key == "desktop" and shutil.which("desktop"):
        header(device.name)
        problem("Está apagado o sin conexión")
        if not ask("¿Encenderlo?"):
            print()
            return 1
        if subprocess.run(["desktop", "on"]).returncode != 0:
            return 1
        address = find(device, {})
    if not address:
        header(device.name)
        explain(device, OFF, "")
        print()
        return 1
    if sys.stdout.isatty() and not command:
        print(f"  {accent('›')} {bold(device.name)}  {dim(address)}", flush=True)
    start = time.monotonic()
    code, cut = ssh_open(f"{USER}@{address}", " ".join(command), ssh_options(device))
    if code != 255:
        return code
    state = probe(device, address)
    print()
    if state in (OK, OFF) and (cut or time.monotonic() - start > 20):
        problem(f"Se ha cortado la conexión con {device.the}")
    elif state in (OK, OFF):
        problem(f"{device.name}: ha rechazado la conexión")
        hint("Si has fallado varias veces, espera un minuto y prueba otra vez")
    else:
        explain(device, state, address)
    print()
    return 1


# goto claves


@dataclass
class Key:
    """A public key of assets/ssh: who it belongs to and which file it's in."""

    public: str  # "type data"
    name: str
    file: str = ALLOWED

    @property
    def fingerprint(self) -> str:
        digest = hashlib.sha256(base64.b64decode(self.public.split()[1])).digest()
        return "SHA256:" + base64.b64encode(digest).decode().rstrip("=")


@dataclass
class Report:
    """What a computer says: the keys it accepts and who has entered."""

    managed: set[str] = field(default_factory=set)  # put there by `update`
    extra: set[str] = field(default_factory=set)  # added by hand to ~/.ssh/authorized_keys
    used: dict[str, float] = field(default_factory=dict)  # fingerprint → last time
    sessions: dict[tuple[str, str], str] = field(default_factory=dict)  # (ip, port) → fingerprint
    since: float = 0  # when its log starts; 0 if it doesn't record keys


@dataclass
class Found:
    address: str = ""
    state: str = OFF
    report: Report | None = None


# NixOS, nix-darwin and the Pi keep the accepted keys in different places. macOS has no journal.
INSPECT = """
for f in "/etc/ssh/authorized_keys.d/$(id -un)" "/etc/ssh/nix_authorized_keys.d/$(id -un)"; do
  [ -r "$f" ] && sed 's/^/M /' "$f"
done
[ -r ~/.ssh/authorized_keys ] && sed 's/^/H /' ~/.ssh/authorized_keys
if command -v journalctl >/dev/null; then
  journalctl --no-pager -q -o short-unix 2>/dev/null | head -1 | sed 's/^/S /'
  journalctl --no-pager -q -t sshd -t sshd-session -o short-unix -g 'Accepted publickey' 2>/dev/null | sed 's/^/L /'
fi
echo END
"""
KEY_RE = re.compile(r"(?:^|\s)((?:ssh|ecdsa|sk-ssh|sk-ecdsa)-[\w@.-]+\s+AAAA[\w+/]+=*)(?:\s+(.*))?$")
LOGIN_RE = re.compile(r"^(\d+)\S* .* from (\S+) port (\d+) .*(SHA256:\S+)")
MONTHS = "ene feb mar abr may jun jul ago sep oct nov dic".split()
OLD = "-anterior"  # the key being replaced keeps working under this name until the new one is everywhere


def parse_key(line: str) -> tuple[str, str] | None:
    """("type data", comment) of an authorized_keys line."""
    match = None if line.lstrip().startswith("#") else KEY_RE.search(line.strip())
    return (" ".join(match[1].split()), (match[2] or "").strip()) if match else None


def valid_public(text: str) -> str:
    """"type data" if it's a real public key, "" if not."""
    parsed = parse_key(text)
    if not parsed or not text.strip().startswith(parsed[0].split()[0]):
        return ""
    kind, data = parsed[0].split()
    try:
        raw = base64.b64decode(data, validate=True)
    except ValueError:
        return ""
    size = int.from_bytes(raw[:4], "big")
    return parsed[0] if raw[4:4 + size] == kind.encode() and len(raw) > 4 + size else ""


def read_keys() -> list[Key]:
    out = []
    for file in (ALLOWED, CONTROL, DOT):
        path = REPO / file
        for line in path.read_text(encoding="utf-8").splitlines() if path.is_file() else []:
            if parsed := parse_key(line):
                out.append(Key(parsed[0], parsed[1] or "sin nombre", file))
    return out


def add_line(file: str, public: str, name: str) -> None:
    path = REPO / file
    # The Pi faces the internet: its key is only good from its own address.
    limit = f'from="{PI_ADDRESS}" ' if ON_PI and file == ALLOWED and name == HERE else ""
    path.write_text(f"{path.read_text(encoding='utf-8').rstrip()}\n{limit}{public} {name}\n", encoding="utf-8")


def change_line(file: str, public: str, name: str | None) -> None:
    """Renames a key, or removes it if there's no name."""
    path, out = REPO / file, []
    for line in path.read_text(encoding="utf-8").splitlines():
        if (parsed := parse_key(line)) and parsed[0] == public:
            if name is None:
                continue
            line = f"{line[:line.index(public.split()[1])]}{public.split()[1]} {name}"
        out.append(line)
    path.write_text("\n".join(out) + "\n", encoding="utf-8")


def public_key(key: Path) -> str:
    """"type data" of the key, without its comment. "" if it can't be read."""
    try:
        text = key.with_name(key.name + ".pub").read_text(encoding="utf-8")
    except OSError:
        text = run(["ssh-keygen", "-y", "-P", "", "-f", str(key)])[1]
    return " ".join(text.split()[:2])


def create_key(key: Path, name: str, secret: bool) -> bool:
    if secret:
        print()
        hint("La Raspberry da a internet: su clave lleva contraseña, que te")
        print("    pedirá al entrar. Sin ella, quien la robe no puede usarla.\n")
    SSH_DIR.mkdir(mode=0o700, exist_ok=True)
    cmd = ["ssh-keygen", "-q", "-t", "ed25519", "-C", name, "-f", str(key)]
    if subprocess.run(cmd if secret else [*cmd, "-N", ""]).returncode != 0:
        problem("No se ha creado la clave")
        return False
    if secret and run(["ssh-keygen", "-y", "-P", "", "-f", str(key)])[0] == 0:
        key.unlink()
        key.with_name(key.name + ".pub").unlink(missing_ok=True)
        problem("Aquí la clave necesita contraseña: vuelve a intentarlo")
        return False
    ok(f"Clave creada  {dim(f'~/.ssh/{key.name}')}")
    return True


def unlock() -> None:
    """On the Pi, asks for the key's passphrase once instead of in every step."""
    if not ON_PI or not own_key().is_file() or agent_has_keys():
        return
    values = dict(re.findall(r"(SSH_\w+)=([^;]+);", run(["ssh-agent", "-s"])[1]))
    if "SSH_AGENT_PID" not in values:
        return
    os.environ.update(values)
    atexit.register(run, ["ssh-agent", "-k"])
    subprocess.run(["ssh-add", "-q", str(own_key())])
    print()


def git(*args: str) -> tuple[int, str, str]:
    return run(["git", "-C", str(REPO), *args], timeout=40)


def sync() -> None:
    """The list as it is on GitHub, since any computer can change it. If it can't, a later push says so."""
    if git("fetch", "--quiet")[0] == 0:
        git("merge", "--ff-only", "--quiet", "@{u}")


def unpublished() -> bool:
    files = ("--", ALLOWED, CONTROL, DOT)
    return git("diff", "--quiet", "HEAD", *files)[0] != 0 or git("diff", "--quiet", "@{u}...HEAD", *files)[0] != 0


def publish(message: str) -> bool:
    """Commits the lists and uploads them. Whether they ended up on GitHub."""
    others = git("log", "--format=%s", "@{u}..HEAD")[1].splitlines()
    if others:
        print()
        problem("Se subirán también estos commits, que aún no están en GitHub:")
        for subject in others:
            print(f"    {dim(subject)}")
        if not ask("¿Subirlo todo?"):
            print()
            hint(f"Sin subir. Vuelve a {bold('goto claves')} cuando quieras")
            return False
        print()
    step = Spinner("Subiendo la lista a GitHub").start()
    code, err = 0, ""
    if git("diff", "--quiet", "HEAD", "--", ALLOWED, CONTROL, DOT)[0] != 0:
        code, out, err = git("commit", "--quiet", "-m", message, "--", ALLOWED, CONTROL, DOT)
        err = err or out
    if code == 0:
        code, _, err = git("push", "--quiet")
    step.finish(code == 0, "Lista subida a GitHub" if code == 0 else "No se ha podido subir")
    if code != 0:
        print(f"    {dim(last_line(err))}")
        hint(f"Prueba {bold('update')} y luego {bold(f'git -C {REPO} push')}")
    return code == 0


def read_report(text: str, on_pi: bool) -> Report | None:
    if "END" not in text.splitlines():
        return None
    report = Report()
    for line in text.splitlines():
        kind, _, rest = line.partition(" ")
        if kind in ("M", "H") and (parsed := parse_key(rest)):
            # On the Pi, `update` writes ~/.ssh/authorized_keys itself.
            (report.managed if kind == "M" or on_pi else report.extra).add(parsed[0])
        elif kind == "S":
            report.since = float(re.match(r"\d*", rest)[0] or 0)
        elif kind == "L" and (match := LOGIN_RE.match(rest)):
            when, ip, port, fingerprint = match.groups()
            report.used[fingerprint] = max(report.used.get(fingerprint, 0), float(when))
            report.sessions[ip, port] = fingerprint
    return report


def inspect(device: Device, known: dict[str, str]) -> Found:
    if device.key == HERE:
        return Found(state=OK, report=read_report(run(["sh", "-c", INSPECT])[1], ON_PI))
    address = find(device, known)
    if not address:
        return Found()
    cmd = ["ssh", "-o", "BatchMode=yes", *ssh_options(device), f"{USER}@{address}", f"sh -c {shlex.quote(INSPECT)}"]
    report = read_report(run(cmd, timeout=20)[1], device.key == "pi")
    return Found(address, OK if report else probe(device, address), report)


def survey() -> dict[str, Found]:
    step = Spinner("Mirando los equipos").start()
    known = tailscale_addresses(tailscale())
    with ThreadPoolExecutor(len(DEVICES)) as pool:
        found = dict(zip((d.key for d in DEVICES), pool.map(lambda d: inspect(d, known), DEVICES)))
    step.finish(True, "Equipos revisados")
    return found


def wanted(device: Device, keys: list[Key]) -> set[str]:
    return {k.public for k in keys if k.file != CONTROL or device.key != "pi"}


def outdated(keys: list[Key], found: dict[str, Found]) -> list[Device]:
    return [d for d in DEVICES if (r := found[d.key].report) and r.managed != wanted(d, keys)]


def day(when: float) -> str:
    then, now = time.localtime(when), time.localtime()
    if then[:3] == now[:3]:
        return "hoy"
    return f"{then.tm_mday} {MONTHS[then.tm_mon - 1]}" + (f" {then.tm_year}" if then.tm_year != now.tm_year else "")


def show(keys: list[Key], found: dict[str, Found]) -> None:
    reports = [f.report for f in found.values() if f.report]
    since = min((r.since for r in reports if r.since), default=0)
    mine = {public_key(own_key()), public_key(SSH_DIR / "tphome") if ON_PI else ""}
    size = max((len(k.name) for k in keys), default=0)
    print()
    for key in keys:
        last = max((r.used.get(key.fingerprint, 0) for r in reports), default=0)
        used = f"usada {day(last)}" if last else f"sin uso desde el {day(since)}" if since else "uso desconocido"
        notes = [n for n, on in (("este equipo", key.public in mine), ("solo control", key.file == CONTROL), ("solo TPDot", key.file == DOT)) if on]
        dot = green("●") if last else dim("○")
        print(f"  {dot} {bold(key.name.ljust(size))}  {used}{dim('  ' + ', '.join(notes)) if notes else ''}")
    print()
    late = outdated(keys, found)
    listed = {k.public for k in keys}
    for device in DEVICES:
        f = found[device.key]
        if not f.report:
            if f.state == OFF:
                print(f"  {dim('○')} {device.name}: {dim('sin conexión, no se ha podido mirar')}")
            elif f.state == OK:
                problem(f"{device.name}: no ha dicho qué claves acepta")
            else:
                explain(device, f.state, f.address)
            continue
        if device in late:
            left = len(f.report.managed - wanted(device, keys))
            missing = len(wanted(device, keys) - f.report.managed)
            parts = [p for p in (f"acepta {left} ya retirada{'s' if left > 1 else ''}" if left else "", f"le falta{'n' if missing > 1 else ''} {missing}" if missing else "") if p]
            problem(f"{device.name}: necesita update  {dim(', '.join(parts))}")
        else:
            ok(f"{device.name}: al día")
        if strange := f.report.extra - listed:
            problem(f"{device.name}: acepta {len(strange)} fuera de la lista, en su ~/.ssh/authorized_keys")
    if since and any(d.key == "mac" for d in DEVICES):
        print(f"\n  {dim('El uso no cuenta las entradas al Mac, que no las guarda.')}")


def apply(keys: list[Key], found: dict[str, Found]) -> dict[str, Found]:
    """Runs `update` on the computers whose keys aren't the ones in the list."""
    late = outdated(keys, found)
    for device in late:
        print(f"\n  {accent('›')} {bold('update')} en {device.the}\n", flush=True)
        if device.key == HERE:
            subprocess.run(["dotfiles", "update"])
        else:
            # As if he had typed it there: over SSH there may be almost no PATH.
            ssh_open(f"{USER}@{found[device.key].address}", "exec \"$SHELL\" -lic 'dotfiles update'", ssh_options(device))
    if late:
        print()
        found = survey()
        for device in late:
            if device in outdated(keys, found) or not found[device.key].report:
                problem(f"{device.name}: sigue sin la lista nueva")
            else:
                ok(f"{device.name}: al día")
    for device in DEVICES:
        if found[device.key].state in (DENIED, NO_KEY):
            problem(f"{device.name}: aún no conoce este equipo. Haz {bold('goto claves aplicar')} en otro que ya entre")
        elif not found[device.key].report:
            problem(f"{device.name}: pendiente. Haz {bold('update')} allí o vuelve a {bold('goto claves aplicar')}")
    return found


def read_line(question: str) -> str:
    if not sys.stdin.isatty():
        return ""
    try:
        return input(f"  {question} ").strip()
    except EOFError:
        return ""


def add_own() -> int:
    """This computer's key: creates it if needed and authorises it."""
    key = own_key()
    if not is_private_key(key):
        if not ask("Este equipo no tiene clave. ¿Crearla y autorizarla en los demás?"):
            return 1
        if not create_key(key, HERE, ON_PI):
            return 1
    elif not ask("Los demás equipos no conocen la clave de este. ¿Autorizarla?"):
        return 1
    public = public_key(key)
    if not public:
        problem(f"No se puede leer la parte pública de ~/.ssh/{key.name}")
        return 1
    print()
    if any(k.name == HERE and k.public != public for k in read_keys()):
        problem(f"Ya hay otra clave llamada {bold(HERE)}: quítala antes con {bold(f'goto claves quitar {HERE}')}")
        return 1
    if public not in {k.public for k in read_keys()}:
        add_line(ALLOWED, public, HERE)
    if not publish(f"chore: allow the ssh key of the {HERE}"):
        return 1
    apply(read_keys(), survey())
    return 0


def cmd_add(name: str) -> int:
    """A key made somewhere else, like the phone's."""
    print(f"  {dim('Pega la clave pública del otro aparato, la que empieza por ssh-ed25519.')}")
    text = read_line("Clave:")
    if "PRIVATE" in text:
        problem("Esa es la privada: no debe salir de su aparato. Haz una nueva allí")
        return 1
    public = valid_public(text)
    if not public:
        problem("No es una clave pública válida")
        return 1
    keys = read_keys()
    if same := next((k for k in keys if k.public == public), None):
        ok(f"Ya estaba, como {bold(same.name)}")
        return 0
    name = (name or read_line("Nombre (por ejemplo, ipad):")).lower()
    if not re.fullmatch(r"[a-z0-9][a-z0-9-]*", name):
        problem("El nombre solo puede llevar letras sin tilde, números y guiones")
        return 1
    if name in {k.name for k in keys}:
        problem(f"Ya hay una clave llamada {bold(name)}")
        return 1
    if not ask(f"¿Dejar que {bold(name)} entre en todos tus equipos? Se sube a GitHub y se actualizan"):
        return 1
    print()
    add_line(ALLOWED, public, name)
    if not publish(f"chore: allow the ssh key of the {name}"):
        return 1
    apply(read_keys(), survey())
    return 0


def current_session(found: dict[str, Found]) -> str:
    """The fingerprint this very terminal came in with, if it's an SSH one."""
    parts = os.environ.get("SSH_CONNECTION", "").split()
    here = found.get(HERE)
    return here.report.sessions.get((parts[0], parts[1]), "") if len(parts) == 4 and here and here.report else ""


def cmd_remove(name: str, found: dict[str, Found] | None = None) -> int:
    name = name or read_line("¿Cuál quitas? Escribe su nombre:")
    key = next((k for k in read_keys() if k.name == name), None)
    if key is None:
        problem(f"No hay ninguna clave llamada «{name}»")
        return 1
    if key.public == public_key(own_key()):
        problem("Es la de este equipo: te quedarías sin entrar en los demás")
        hint(f"Cámbiala con {bold('goto claves renovar')}, o quítala desde otro equipo")
        return 1
    new = own_key().with_name(own_key().name + ".new")
    if is_private_key(new) and key.public == public_key(new):
        problem("Es la nueva de este equipo, con el cambio a medias")
        hint(f"Termínalo con {bold('goto claves renovar')}")
        return 1
    if key.file == CONTROL:
        problem("Con ella la Raspberry controla el sobremesa y el Mac")
        hint(f"Cámbiala allí con {bold('goto claves renovar control')}")
        return 1
    found = found or survey()
    if key.fingerprint == current_session(found):
        problem("Es la que estás usando ahora mismo para entrar aquí")
        return 1
    if not ask(f"¿Quitar {bold(name)}? Se sube a GitHub y se actualizan los equipos"):
        return 1
    print()
    change_line(key.file, key.public, None)
    if not publish(f"chore: remove the ssh key of the {name}"):
        return 1
    found = apply(read_keys(), found)
    left = [d.name for d in DEVICES if (r := found[d.key].report) and key.public in r.managed | r.extra]
    unknown = [d.name for d in DEVICES if not found[d.key].report]
    print()
    if left:
        problem(f"{bold(name)} todavía entra en: {', '.join(left)}")
    elif unknown:
        problem(f"{bold(name)} puede entrar aún en: {', '.join(unknown)}")
    else:
        ok(f"{bold(name)} ya no entra en ningún equipo")
    return 1 if left else 0


def cmd_renew(which: str) -> int:
    """Swaps a key of this computer. The old one goes only when the new one opens every computer."""
    control = which == "control"
    if which not in ("", "control") or (control and not ON_PI):
        problem("Cada equipo renueva la suya. La de control, solo la Raspberry")
        return 2
    path = SSH_DIR / "tphome" if control else own_key()
    file, name = (CONTROL, "control") if control else (ALLOWED, HERE)
    new = path.with_name(path.name + ".new")
    old = public_key(path) if is_private_key(path) else ""
    if not old or old not in {k.public for k in read_keys()}:
        problem("Esta clave aún no está autorizada, no hay nada que renovar")
        return 1
    if is_private_key(new):
        hint("Sigo con la renovación que quedó a medias")
    else:
        if not ask("¿Crear una clave nueva y cambiarla en todos los equipos? Se sube a GitHub y se actualizan"):
            return 1
        print()
        if not create_key(new, name, ON_PI and not control):
            return 1
    public = public_key(new)
    if not public:
        problem(f"No se puede leer la parte pública de ~/.ssh/{new.name}")
        return 1
    if public not in {k.public for k in read_keys()}:
        change_line(file, old, name + OLD)
        add_line(file, public, name)
    if unpublished() and not publish(f"chore: renew the ssh key of the {name}"):
        return 1
    found = apply(read_keys(), survey())

    print()
    pending = []
    for device in DEVICES:
        if device.key == HERE or (control and device.key == "pi"):
            continue
        address = found[device.key].address
        if address and probe(device, address, new) == OK:
            ok(f"{device.name}: la clave nueva entra")
        else:
            problem(f"{device.name}: la clave nueva aún no entra")
            pending.append(device.the)
    if pending:
        print()
        hint("La anterior sigue funcionando. Cuando estén encendidos y al día,")
        print(f"    termina con {bold('goto claves renovar' + (' control' if control else ''))}")
        return 1
    new.replace(path)
    new.with_name(new.name + ".pub").replace(path.with_name(path.name + ".pub"))
    change_line(file, old, None)
    ok("Clave cambiada en este equipo")
    if not publish(f"chore: remove the old ssh key of the {name}"):
        return 1
    apply(read_keys(), survey())
    return 0


def cmd_apply(found: dict[str, Found] | None = None) -> int:
    keys = read_keys()
    if unpublished() and not publish("chore: update the ssh keys"):
        return 1
    found = found or survey()
    if not outdated(keys, found):
        ok("Los equipos encendidos ya están al día")
    found = apply(keys, found)
    return 1 if outdated(keys, found) else 0


def overview() -> int:
    key = own_key()
    public = public_key(key) if is_private_key(key) else ""
    if not public or public not in {k.public for k in read_keys()}:
        code = add_own()
        print()
        return code
    found = survey()
    show(read_keys(), found)
    if not sys.stdin.isatty():
        print()
        return 0
    pending = unpublished() or outdated(read_keys(), found)
    if unpublished():
        problem("La lista tiene cambios sin subir a GitHub")
    options = [("a", "añadir"), ("x", "quitar"), ("r", "renovar la de este equipo"), *([("u", "aplicar lo pendiente")] if pending else [])]
    print("\n  " + "   ".join(f"{accent(k)} {text}" for k, text in options) + f"   {dim('Intro para salir')}")
    choice = read_line("›").lower()
    print()
    if choice == "a":
        return cmd_add("")
    if choice == "x":
        return cmd_remove("", found)
    if choice == "r":
        return cmd_renew("")
    if choice == "u" and pending:
        return cmd_apply(found)
    return 0


def cmd_keys(args: list[str]) -> int:
    action, rest = (args[0].lower() if args else ""), (args[1] if len(args) > 1 else "")
    actions = {"añadir": cmd_add, "anadir": cmd_add, "quitar": cmd_remove, "renovar": cmd_renew}
    if len(args) > 2 or (action and action != "aplicar" and action not in actions) or (action == "aplicar" and rest):
        print(USAGE, file=sys.stderr)
        return 2
    header("claves SSH")
    if not (REPO / ALLOWED).is_file():
        problem(f"Los dotfiles no están en este equipo  {dim(str(REPO))}\n")
        return 1
    unlock()
    sync()
    code = overview() if not action else cmd_apply() if action == "aplicar" else actions[action](rest)
    print()
    return code


# Menu


class State:
    """Where each computer is and whether it can be entered, checked in the background."""

    def __init__(self) -> None:
        self.found: dict[str, tuple[str, str]] = {}  # device → (address, state)

    def poll(self) -> None:
        while True:
            known = tailscale_addresses(tailscale())

            def check(device: Device) -> None:
                address = find(device, known)
                before = self.found.get(device.key, ("", OFF))
                # The keys only once: sshd blocks for a while whoever tries too often.
                state = before[1] if address and address == before[0] and before[1] != OFF else probe(device, address)
                self.found[device.key] = (address, state)

            with ThreadPoolExecutor(len(DEVICES)) as pool:
                list(pool.map(check, [d for d in DEVICES if d.key != HERE]))
            time.sleep(15)


def menu_lines(st: State, message: Message) -> list[Line]:
    lines: list[Line] = [("GOTO", "title"), ("", "")]
    needs_key = False
    size = min(max(len(d.name) for d in DEVICES), 12)
    cols = shutil.get_terminal_size().columns
    for i, device in enumerate(DEVICES):
        key = paint("1;35", f"[{i + 1}]")
        if device.key == HERE:
            lines.append((f"{paint('90', '[·]')} {paint('90', fit(device.name, size) + '    estás aquí')}", "raw"))
            continue
        address, state = st.found.get(device.key, ("", ""))
        needs_key = needs_key or state in (NO_KEY, DENIED)
        code, dot, text = STATES.get(state, ("90", "·", "buscando…"))
        if state == OK:
            text += f" · {address}"
        room = max(0, cols - size - 8)
        lines.append((f"{key} {fit(device.name, size)}  {paint(code, dot)} {paint('90', fit(text, min(room, len(text))))}", "raw"))
    lines += [("", ""), ("[c] " + ("Arreglar las claves" if needs_key else "Revisar las claves"), "key"), ("[q] Salir", "key"), ("", ""), message.line()]
    return lines


def menu() -> int:
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    signal.signal(signal.SIGHUP, lambda *_: sys.exit(129))
    st, message = State(), Message()
    threading.Thread(target=st.poll, daemon=True).start()
    chosen = None
    with Terminal() as term:
        while chosen is None:
            term.draw(menu_lines(st, message))
            key = term.key()
            if key == "q":
                return 0
            if key == "c":
                break
            if key and key.isdigit() and 1 <= int(key) <= len(DEVICES):
                device = DEVICES[int(key) - 1]
                if device.key == HERE:
                    message.say(f"Ya estás en {device.the}")
                else:
                    chosen = device
    return cmd_connect(chosen, []) if chosen else cmd_keys([])


def main(argv: list[str]) -> int:
    if not argv:
        if sys.stdin.isatty() and sys.stdout.isatty():
            return menu()
        print(USAGE)
        return 2
    name = argv[0].lower()
    if name in ("-h", "--help", "help"):
        print(USAGE)
        return 0
    if name in ("claves", "keys"):
        return cmd_keys(argv[1:])
    device = next((d for d in DEVICES if name in (d.key, *d.aliases)), None)
    if device is None:
        print(f"goto: no conozco «{argv[0]}»\n{USAGE}", file=sys.stderr)
        return 2
    return cmd_connect(device, argv[1:])


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except KeyboardInterrupt:
        print()
        sys.exit(130)
