"""goto: SSH to the other computers without remembering addresses or keys."""

import json
import os
import platform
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
ALLOWED = "assets/ssh/authorized_keys"
PI_ADDRESS = "100.117.91.125"
USAGE = """uso: goto [desktop | mac | pi] [comando]

  (nada)   abre el menú, con los equipos y si se puede entrar
  desktop  entra en ese equipo por SSH (también mac o pi)
  claves   revisa la clave de este equipo y la autoriza en los demás"""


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
        found = sorted(p for p in SSH_DIR.iterdir() if p.is_file() and is_private_key(p))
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


def probe(device: Device, address: str) -> str:
    """Whether this computer's keys open `device`, without asking for anything."""
    if not address:
        return OFF
    if not keys_for(device) and not (ON_PI and agent_has_keys()):
        return NO_KEY
    code, _, err = run(["ssh", "-v", "-o", "BatchMode=yes", *ssh_options(device), f"{USER}@{address}", "true"], timeout=15)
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


def public_key(key: Path) -> str:
    """"type data" of the key, without its comment. "" if it can't be read."""
    try:
        text = key.with_name(key.name + ".pub").read_text(encoding="utf-8")
    except OSError:
        text = run(["ssh-keygen", "-y", "-P", "", "-f", str(key)])[1]
    return " ".join(text.split()[:2])


def create_key(key: Path) -> bool:
    print()
    if ON_PI:
        hint("La Raspberry da a internet: su clave lleva contraseña, que te")
        print("    pedirá al entrar. Sin ella, quien la robe no puede usarla.")
    if not ask("¿Crear la clave de este equipo?"):
        return False
    print()
    SSH_DIR.mkdir(mode=0o700, exist_ok=True)
    cmd = ["ssh-keygen", "-q", "-t", "ed25519", "-C", f"goto-{HERE}", "-f", str(key)]
    if subprocess.run(cmd if ON_PI else [*cmd, "-N", ""]).returncode != 0:
        problem("No se ha creado la clave")
        return False
    if ON_PI and run(["ssh-keygen", "-y", "-P", "", "-f", str(key)])[0] == 0:
        key.unlink()
        key.with_name(key.name + ".pub").unlink(missing_ok=True)
        problem("Aquí la clave necesita contraseña: vuelve a intentarlo")
        return False
    ok(f"Clave creada  {dim(f'~/.ssh/{key.name}')}")
    return True


def git(*args: str) -> tuple[int, str, str]:
    return run(["git", "-C", str(REPO), *args], timeout=40)


def authorise(public: str) -> bool:
    """Adds the key to the dotfiles and uploads it. Whether it ended up on GitHub."""
    path = REPO / ALLOWED
    if git("fetch", "--quiet")[0] == 0:
        # Up to date first, so it can be uploaded. If it can't, the push says so.
        git("merge", "--ff-only", "--quiet", "@{u}")
    text = path.read_text(encoding="utf-8")
    if public not in text:
        limit = f'from="{PI_ADDRESS}" ' if ON_PI else ""
        path.write_text(f"{text.rstrip()}\n{limit}{public} goto-{HERE}\n", encoding="utf-8")
    ok(f"Añadida a los dotfiles  {dim(ALLOWED)}")
    if not ask("¿Subirla a GitHub?"):
        print()
        hint(f"Cuando quieras, haz commit y push de {ALLOWED}")
        return False
    print()
    step = Spinner("Subiéndola a GitHub").start()
    code, _, err = 0, "", ""
    if git("diff", "--quiet", "HEAD", "--", ALLOWED)[0] != 0:
        code, out, err = git("commit", "--quiet", "-m", f"chore: allow the ssh key of the {HERE}", "--", ALLOWED)
        err = err or out
    if code == 0:
        code, _, err = git("push", "--quiet")
    step.finish(code == 0, "Subida a GitHub" if code == 0 else "No se ha podido subir")
    if code != 0:
        print(f"    {dim(last_line(err))}")
        hint(f"Prueba {bold('update')} y luego {bold(f'git -C {REPO} push')}")
    return code == 0


def cmd_keys() -> int:
    header("claves SSH")
    key = own_key()
    usable = keys_for(None)
    if usable:
        key = key if key in usable else usable[0]
        ok(f"Este equipo tiene su clave  {dim(f'~/.ssh/{key.name}')}")
    elif not create_key(key):
        print()
        return 1

    others = [d for d in DEVICES if d.key != HERE]
    step = Spinner("Probando los equipos").start()
    known = tailscale_addresses(tailscale())

    def check(device: Device) -> tuple[str, str]:
        address = find(device, known)
        return address, probe(device, address)

    with ThreadPoolExecutor(len(others)) as pool:
        results = list(zip(others, pool.map(check, others)))
    step.finish(True, "Equipos probados")
    print()
    for device, (address, state) in results:
        if state == OK:
            ok(f"{device.name}: puedes entrar")
        elif state == CHANGED:
            explain(device, state, address)
        else:
            problem(f"{device.name}: {STATES[state][2]}")
    print()

    public = public_key(key)
    if not public:
        problem(f"No se puede leer la parte pública de ~/.ssh/{key.name}\n")
        return 1
    path = REPO / ALLOWED
    if not path.is_file():
        if any(state == DENIED for _, (_, state) in results):
            hint("Los dotfiles no están en este equipo. Añade esta línea a")
            print(f"    {ALLOWED}:\n\n{public} goto-{HERE}\n")
            return 1
        return 0
    denied = [d for d, (_, state) in results if state == DENIED]
    if public in path.read_text(encoding="utf-8"):
        pending = git("diff", "--quiet", "HEAD", "--", ALLOWED)[0] != 0 or git("diff", "--quiet", "@{u}", "HEAD", "--", ALLOWED)[0] != 0
        if pending:
            problem("La clave está en los dotfiles, pero sin subir a GitHub")
            uploaded = authorise(public)
        else:
            uploaded = True
            if not denied:
                ok("La clave está autorizada en todos los equipos al día\n")
                return 0
    else:
        problem("Los demás equipos aún no conocen esta clave")
        if not ask("¿Autorizarla para entrar en todos?"):
            print()
            return 1
        print()
        uploaded = authorise(public)
    if uploaded:
        names = ", ".join(d.the for d in denied or others)
        hint(f"Falta hacer {bold('update')} en: {names}")
        print(f"    {dim('y desde aquí ya podrás entrar')}")
    print()
    return 0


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
    return cmd_connect(chosen, []) if chosen else cmd_keys()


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
    if name in ("claves", "keys") and len(argv) == 1:
        return cmd_keys()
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
