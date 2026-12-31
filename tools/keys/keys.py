"""keys: finds, copies, creates and edits the passwords in Bitwarden, from the terminal."""

import base64
import fcntl
import hashlib
import http.client
import json
import os
import re
import secrets
import shutil
import socket
import string
import subprocess
import sys
import termios
import time
import unicodedata
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path
from typing import Any

from cli import accent, bold, dim, green, warn
from tui import Line, Message, Terminal, card, fit, paint, width

BW = "@bw@"
MAC = sys.platform == "darwin"
CLEAR_AFTER = 30  # seconds a secret stays in the clipboard
LOCK_AFTER = 900  # seconds without use until the vault closes
SYNC_AFTER = 600  # seconds until the changes from other devices are looked for again
SYMBOLS = "!@#$%&*-_=+?"
LOGIN, NOTE, CARD, IDENTITY = 1, 2, 3, 4
KINDS = {LOGIN: "", NOTE: "nota", CARD: "tarjeta", IDENTITY: "identidad", 5: "clave SSH"}

USAGE = """uso: keys                    abre el menú
     keys <nombre>           copia su contraseña
     keys <nombre> usuario   copia el usuario
     keys <nombre> codigo    copia el código 2FA
     keys nueva              guarda una entrada nueva
     keys generar [largo]    copia una contraseña al azar
     keys sync               trae los cambios de otros aparatos
     keys bloquear           cierra la bóveda
     keys cuenta             cambia de cuenta"""


class Trouble(Exception):
    """Something the user has to know, already in words."""


class WrongFolder(Trouble):
    """The folder written in the form doesn't exist."""


class NoAccount(Exception):
    """Nobody has signed in on this computer."""


class Locked(Exception):
    """The vault has to be opened first."""


# The vault. Everything about Bitwarden is in this class, so that another
# manager only needs one with the same methods.


@dataclass
class Entry:
    id: str
    name: str
    kind: int
    user: str = ""
    sites: list[str] = field(default_factory=list)
    folder: str = ""
    favorite: bool = False
    has_code: bool = False
    period: int = 30
    reprompt: bool = False


class Connection(http.client.HTTPConnection):
    """HTTP over a socket file, which only this user can open: no port for others to knock on."""

    def __init__(self, path: Path) -> None:
        # The host is only the name bw expects; nothing goes out to the network.
        super().__init__("localhost", 8087, timeout=60)
        self.path = path

    def connect(self) -> None:
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(self.timeout)
        self.sock.connect(str(self.path))


class Vault:
    """Bitwarden, through `bw serve`: its own program, waiting in the background."""

    folder = Path.home() / ".cache/keys"
    door = folder / "bw.sock"
    used = folder / "used"  # touched with every use; without it, the program stops

    def call(self, method: str, path: str, body: Any = None, use: bool = True) -> Any:
        if use and self.used.exists():
            self.used.touch()
        try:
            return self.send(method, path, body)
        except (FileNotFoundError, ConnectionRefusedError):
            self.start()
            return self.send(method, path, body)

    def send(self, method: str, path: str, body: Any) -> Any:
        link = Connection(self.door)
        try:
            link.request(method, path, None if body is None else json.dumps(body), {"Content-Type": "application/json"})
            answer = json.loads(link.getresponse().read())
        except (FileNotFoundError, ConnectionRefusedError):
            raise
        except (OSError, http.client.HTTPException, ValueError) as e:
            raise Trouble("Bitwarden no responde") from e
        finally:
            link.close()
        if not answer.get("success"):
            text = answer.get("message") or "Bitwarden ha fallado"
            if "locked" in text.lower():
                raise Locked
            if "fetch" in text.lower():
                text = "No hay conexión con Bitwarden"
            raise Trouble(text)
        return answer.get("data")

    def start(self) -> None:
        # Without an account, `bw serve` doesn't even start.
        res = subprocess.run([BW, "status"], env=self.env(), stdin=subprocess.DEVNULL, capture_output=True, text=True)
        if '"unauthenticated"' in res.stdout:
            raise NoAccount
        self.folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        self.folder.chmod(0o700)
        self.used.touch()
        subprocess.Popen(
            [sys.argv[0], "--serve"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True,
        )
        for _ in range(150):
            time.sleep(0.1)
            try:
                self.send("GET", "/status", None)
                return
            except (FileNotFoundError, ConnectionRefusedError):
                pass
        raise Trouble("El programa de Bitwarden no arranca")

    def serve(self) -> int:
        """The background process: bw, until nobody uses it for a while. The vault is only open in its memory."""
        os.umask(0o077)
        with open(self.folder / "lock", "w") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except OSError:
                return 0  # there's one already
            self.door.unlink(missing_ok=True)
            child = subprocess.Popen([BW, "serve", "--hostname", f"unix://{self.door}"], env=self.env())
            try:
                while child.poll() is None and self.used.exists() and time.time() - self.used.stat().st_mtime < LOCK_AFTER:
                    time.sleep(1)
            finally:
                child.terminate()
                child.wait()
                self.door.unlink(missing_ok=True)
        return 0

    def stop(self) -> None:
        self.used.unlink(missing_ok=True)
        for _ in range(100):
            if not self.door.exists():
                return
            time.sleep(0.1)

    def env(self) -> dict[str, str]:
        return {k: v for k, v in os.environ.items() if k != "BW_SESSION"}

    def info(self) -> dict[str, Any]:
        return self.call("GET", "/status")["template"]

    def status(self) -> str:
        return self.info()["status"]

    def sign_in(self, server: str) -> bool:
        """bw asks for the email, the password and the codes itself, in the terminal."""
        self.stop()
        subprocess.run([BW, "logout"], env=self.env(), capture_output=True)
        res = subprocess.run([BW, "config", "server", server], env=self.env(), capture_output=True, text=True)
        if res.returncode:
            raise Trouble(res.stderr.strip() or "No se puede elegir ese servidor")
        # What it prints when done is a key to the vault: nobody needs it.
        return subprocess.run([BW, "login", "--raw"], env=self.env(), stdout=subprocess.DEVNULL).returncode == 0

    def unlock(self, password: str) -> bool:
        try:
            self.call("POST", "/unlock", {"password": password})
        except Trouble as e:
            if "decryption" in str(e) or "nvalid master password" in str(e):
                return False
            raise
        return True

    def lock(self) -> None:
        self.call("POST", "/lock")

    def sync(self) -> None:
        self.call("POST", "/sync")

    def refresh(self) -> None:
        """Brings the changes from other devices, if it's been a while. Without network, the copy here is used."""
        last = self.info().get("lastSync")
        if not last or time.time() - datetime.fromisoformat(last).timestamp() > SYNC_AFTER:
            try:
                self.sync()
            except Trouble:
                pass

    def folders(self) -> dict[str, str]:
        return {f["id"]: f["name"] for f in self.call("GET", "/list/object/folders")["data"] if f.get("id")}

    def entries(self) -> list[Entry]:
        folders = self.folders()
        found = []
        for item in self.call("GET", "/list/object/items")["data"]:
            login = item.get("login") or {}
            period = re.search(r"[?&]period=([1-9]\d*)", login.get("totp") or "")
            found.append(Entry(
                item["id"], item.get("name") or "(sin nombre)", item["type"], login.get("username") or "",
                [u["uri"] for u in login.get("uris") or [] if u.get("uri")],
                folders.get(item.get("folderId") or "", ""), bool(item.get("favorite")),
                bool(login.get("totp")), int(period[1]) if period else 30, bool(item.get("reprompt")),
            ))
        return sorted(found, key=lambda e: (not e.favorite, plain(e.name)))

    def item(self, entry: Entry) -> dict[str, Any]:
        return self.call("GET", f"/object/item/{entry.id}")

    def code(self, entry: Entry, use: bool = True) -> tuple[str, float]:
        """The current two-step code and when it stops working."""
        until = (time.time() // entry.period + 1) * entry.period
        return self.call("GET", f"/object/totp/{entry.id}", use=use)["data"], until

    def create(self, item: dict[str, Any]) -> None:
        self.call("POST", "/object/item", item)

    def replace(self, entry_id: str, item: dict[str, Any]) -> None:
        self.call("PUT", f"/object/item/{entry_id}", item)

    def favorite(self, entry: Entry) -> None:
        self.replace(entry.id, {**self.item(entry), "favorite": not entry.favorite})

    def trash(self, entry: Entry) -> None:
        self.call("DELETE", f"/object/item/{entry.id}")


# Small pieces


def plain(text: str) -> str:
    """Lower case and without accents, to search and sort."""
    return "".join(c for c in unicodedata.normalize("NFD", text.lower()) if not unicodedata.combining(c))


def site(uri: str) -> str:
    return uri.split("://")[-1].split("/")[0].removeprefix("www.")


def matching(entries: list[Entry], query: str) -> list[Entry]:
    """The ones with every word somewhere; first those whose name starts with it."""
    words = plain(query).split()
    if not words:
        return entries

    def text(e: Entry) -> str:
        return plain(" ".join([e.name, e.user, e.folder, *map(site, e.sites)]))

    found = [e for e in entries if all(w in text(e) for w in words)]
    start = " ".join(words)
    return sorted(found, key=lambda e: (not plain(e.name).startswith(start), start not in plain(e.name)))


def generate(size: int = 20) -> str:
    """A random password with every kind of character in it."""
    kinds = [string.ascii_lowercase, string.ascii_uppercase, string.digits, SYMBOLS]
    while True:
        password = "".join(secrets.choice("".join(kinds)) for _ in range(size))
        if size < len(kinds) or all(any(c in kind for c in password) for kind in kinds):
            return password


# The clipboard. Secrets are marked as such, so that histories skip them.

MAC_COPY = """ObjC.import('AppKit');
const text = $.NSString.alloc.initWithDataEncoding($.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile, $.NSUTF8StringEncoding);
const board = $.NSPasteboard.generalPasteboard;
board.clearContents;
board.setStringForType(text, 'public.utf8-plain-text');
board.setStringForType('', 'org.nspasteboard.ConcealedType');"""


def remote() -> bool:
    return bool(os.environ.get("SSH_CONNECTION")) or not (MAC or os.environ.get("WAYLAND_DISPLAY"))


def set_clipboard(text: str) -> None:
    if remote():
        # Over SSH, the terminal puts it in the clipboard of the computer in front.
        sys.stdout.write(f"\x1b]52;c;{base64.b64encode(text.encode()).decode()}\x07")
        sys.stdout.flush()
        return
    cmd = ["osascript", "-l", "JavaScript", "-e", MAC_COPY] if MAC else ["wl-copy", "--sensitive"]
    try:
        subprocess.run(cmd, input=text.encode(), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10, check=True)
    except (OSError, subprocess.SubprocessError) as e:
        raise Trouble("No se puede usar el portapapeles") from e


def clipboard() -> bytes:
    cmd = ["pbpaste"] if MAC else ["wl-paste", "--no-newline"]
    return subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, timeout=10).stdout


def copy(text: str, secret: bool = True) -> str:
    """Copies it and says what happens next. A secret is wiped later, unless something else was copied."""
    set_clipboard(text)
    if not secret:
        return ""
    if remote():
        return "  (bórrala tú del portapapeles)"
    # Another process, so it's wiped even with keys closed. It only knows a fingerprint of the secret.
    child = subprocess.Popen(
        [sys.argv[0], "--clear"], stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True,
    )
    assert child.stdin
    child.stdin.write(hashlib.sha256(text.encode()).hexdigest().encode())
    child.stdin.close()
    return f"  (se borra en {CLEAR_AFTER} s)"


def clear_later() -> int:
    mark = sys.stdin.read().strip()
    time.sleep(CLEAR_AFTER)
    if hashlib.sha256(clipboard()).hexdigest() == mark:
        subprocess.run(["pbcopy"] if MAC else ["wl-copy", "--clear"], stdin=subprocess.DEVNULL, timeout=10)
    return 0


def open_site(uri: str) -> None:
    if "://" not in uri:
        uri = f"https://{uri}"
    if not uri.startswith(("http://", "https://")):
        raise Trouble("Esa dirección no es una web")
    subprocess.Popen(
        ["open" if MAC else "xdg-open", uri],
        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True,
    )


# Screens

UP, DOWN, LEFT, RIGHT = "\x1b[A", "\x1b[B", "\x1b[D", "\x1b[C"
ENTER, TAB, SHIFT_TAB, ESC, CTRL_C = "\r", "\t", "\x1b[Z", "\x1b", "\x03"
BACKSPACES = ("\x7f", "\x08")
PASTE, PASTE_END = "\x1b[200~", "\x1b[201~"
KEY_RE = re.compile(r"\x1b\[200~.*?(?:\x1b\[201~|$)|\x1b\[[0-9;]*[A-Za-z~]|\x1bO.|.", re.S)


def ctrl(letter: str) -> str:
    return chr(ord(letter) - 96)


class Screen(Terminal):
    """The shared full screen, with every key reaching the program: Ctrl ones too."""

    def __enter__(self) -> "Screen":
        super().__enter__()
        self.waiting: list[str] = []
        mode = termios.tcgetattr(self.fd)
        mode[0] &= ~(termios.IXON | termios.ICRNL)
        mode[3] &= ~(termios.ISIG | termios.IEXTEN)
        termios.tcsetattr(self.fd, termios.TCSADRAIN, mode)
        # Pasted text comes marked, so that a line break in it isn't an Enter.
        sys.stdout.write("\x1b[?2004h")
        return self

    def __exit__(self, *args: object) -> None:
        sys.stdout.write("\x1b[?2004l")
        super().__exit__(*args)

    def press(self, timeout: float = 0.25) -> str:
        """A key, or a whole piece of pasted text; empty if there was nothing."""
        if not self.waiting:
            got = self.read(timeout)
            if got is None:
                return ""
            if got == "":
                return CTRL_C  # the terminal is gone
            while PASTE in got and PASTE_END not in got and (more := self.read(1)):
                got += more
            # Keys pressed fast come together.
            self.waiting = KEY_RE.findall(got)
        key = self.waiting.pop(0)
        if key.startswith(PASTE):
            return " ".join(key.removeprefix(PASTE).removesuffix(PASTE_END).splitlines())
        return {"\n": ENTER, "\x1bOA": UP, "\x1bOB": DOWN, "\x1bOC": RIGHT, "\x1bOD": LEFT}.get(key, key)


def typed(key: str) -> str:
    return "" if key.startswith("\x1b") else "".join(c for c in key if c.isprintable())


def size() -> tuple[int, int]:
    """Columns for the card and rows of the screen."""
    term = shutil.get_terminal_size()
    return min(78, term.columns), term.lines


def options(pairs: list[tuple[str, str]], w: int) -> list[Line]:
    """The keys at the bottom, in as many lines as they need."""
    rows, row = [], ""
    for key, text in pairs:
        piece = f"{paint('1;35', key)} {paint('90', text)}"
        if row and width(row) + width(piece) + 3 > w:
            rows.append(row)
            row = ""
        row += ("   " if row else "") + piece
    return [(r, "raw") for r in [*rows, row]]


def ask_password(term: Screen, title: str, note: str, check: Any) -> bool:
    """Asks for the master password until `check` accepts it. False if the user leaves."""
    text, error = "", ""
    while True:
        w = min(52, size()[0])
        dots = "•" * min(len(text), w - 6) + paint("7", " ")
        term.draw([
            *[(row, "raw") for row in card(title, note, ["", dots, ""], w)],
            ("", ""), *options([("Intro", "abrir"), ("Esc", "salir")], w), ("", ""), (error, "33"),
        ])
        key = term.press()
        if key in (ESC, CTRL_C):
            return False
        if key == ENTER and text:
            term.draw([(row, "raw") for row in card(title, note, ["", paint("90", "Abriendo…"), ""], w)])
            if check(text):
                return True
            text, error = "", "Esa no es"
        elif key in BACKSPACES:
            text = text[:-1]
        elif key == ctrl("u"):
            text = ""
        else:
            text += typed(key)


def open_vault(term: Screen, vault: Vault) -> bool:
    info = vault.info()
    if info["status"] == "unlocked":
        return True
    return ask_password(term, "Contraseña maestra", info.get("userEmail") or "", vault.unlock)


def allowed(term: Screen, vault: Vault, entry: Entry) -> bool:
    """Some entries ask for the master password every time."""
    return not entry.reprompt or ask_password(term, "Contraseña maestra", "la pide esta entrada", vault.unlock)


@dataclass
class Field:
    label: str
    value: str = ""
    hidden: bool = False


def edit_form(term: Screen, title: str, fields: list[Field], folders: list[str], before: list[str], at: int = 0, error: str = "") -> bool:
    """Lets the user fill the fields in. True to save them."""
    cursor = len(fields[at].value)
    leaving = False
    while True:
        w = size()[0]
        room = w - 4 - 14
        body = [""]
        for i, f in enumerate(fields):
            text = "•" * len(f.value) if f.hidden and i != at else f.value
            if i == at:
                start = max(0, cursor - room + 1)
                part = text[start:start + room]
                pos = cursor - start
                text = part[:pos] + paint("7", part[pos:pos + 1] or " ") + part[pos + 1:]
                body.append(f"{paint('36', fit(f.label, 13))} {text}")
            else:
                body.append(f"{paint('90', fit(f.label, 13))} {fit(text, room).rstrip()}")
            body.append("")
        hint = ""
        if fields[at].label == "Carpeta":
            hint = "Hay: " + (", ".join(folders) or "ninguna")
        elif fields[at].label == "Clave 2FA":
            hint = "La que da la web junto al código QR, para sacar aquí los códigos"
        warning = "Hay cambios sin guardar: Esc otra vez para salir sin ellos" if leaving else error
        term.draw([
            *[(row, "raw") for row in card(title, "", body, w)], ("", ""),
            *options([("Ctrl+S", "guardar"), ("↑↓", "moverse"), ("Ctrl+G", "generar contraseña"), ("Esc", "cancelar")], w),
            ("", ""), (warning or hint, "33" if warning else "90"),
        ])
        key = term.press()
        if not key:
            continue
        f, error = fields[at], ""
        if key == CTRL_C or (key == ESC and (leaving or [x.value for x in fields] == before)):
            return False
        leaving = key == ESC
        if key in (DOWN, TAB, ENTER, UP, SHIFT_TAB):
            at = (at + (-1 if key in (UP, SHIFT_TAB) else 1)) % len(fields)
            cursor = len(fields[at].value)
        elif key == ctrl("s"):
            if fields[0].value.strip():
                return True
            at, cursor, error = 0, 0, "Falta el nombre"
        elif key == ctrl("g"):
            i = next((i for i, x in enumerate(fields) if x.hidden and x.label == "Contraseña"), None)
            if i is not None:
                fields[i].value = generate()
                at, cursor = i, len(fields[i].value)
        elif key == LEFT:
            cursor = max(0, cursor - 1)
        elif key == RIGHT:
            cursor = min(len(f.value), cursor + 1)
        elif key in ("\x1b[H", "\x1bOH", ctrl("a")):
            cursor = 0
        elif key in ("\x1b[F", "\x1bOF", ctrl("e")):
            cursor = len(f.value)
        elif key == ctrl("u"):
            f.value, cursor = f.value[cursor:], 0
        elif key in BACKSPACES:
            if cursor:
                f.value, cursor = f.value[:cursor - 1] + f.value[cursor:], cursor - 1
        elif text := typed(key):
            f.value, cursor = f.value[:cursor] + text + f.value[cursor:], cursor + len(text)


def form_fields(item: dict[str, Any] | None, folder: str, name: str = "") -> list[Field]:
    login = (item or {}).get("login") or {}
    uris = login.get("uris") or []
    fields = [Field("Nombre", (item or {}).get("name") or name)]
    if item is None or item["type"] == LOGIN:
        fields += [
            Field("Usuario", login.get("username") or ""),
            Field("Contraseña", login.get("password") or "", hidden=True),
            Field("Web", uris[0]["uri"] if uris else ""),
            Field("Clave 2FA", login.get("totp") or "", hidden=True),
        ]
    fields.append(Field("Carpeta", folder))
    notes = (item or {}).get("notes") or ""
    if "\n" not in notes:
        # Longer ones are left as they are: this form only has lines.
        fields.append(Field("Notas", notes))
    return fields


def apply_form(item: dict[str, Any], fields: list[Field], folders: dict[str, str]) -> dict[str, Any]:
    """The item with what was written. What the form doesn't show stays as it was."""
    values = {f.label: f.value if f.hidden else f.value.strip() for f in fields}
    wanted = values["Carpeta"]
    folder = next((i for i, n in folders.items() if plain(n) == plain(wanted)), None)
    if wanted and folder is None:
        raise WrongFolder(f"No hay ninguna carpeta «{wanted}»")
    item["name"], item["folderId"] = values["Nombre"], folder
    if "Notas" in values:
        item["notes"] = values["Notas"] or None
    if item["type"] == LOGIN:
        login = item.setdefault("login", {})
        login["username"] = values["Usuario"] or None
        login["password"] = values["Contraseña"] or None
        login["totp"] = values["Clave 2FA"].strip() or None
        uris = login.get("uris") or []
        if values["Web"] != (uris[0]["uri"] if uris else ""):
            first = [{"match": uris[0].get("match") if uris else None, "uri": values["Web"]}] if values["Web"] else []
            uris = first + uris[1:]
        login["uris"] = uris
    return item


def write_entry(term: Screen, vault: Vault, entry: Entry | None, name: str = "") -> str:
    """Creates an entry, or edits one. Returns what to tell the user."""
    folders = vault.folders()
    if entry and not allowed(term, vault, entry):
        return ""
    old = vault.item(entry) if entry else None
    fields = form_fields(old, entry.folder if entry else "", name)
    title = f"Editar {entry.name}" if entry else "Entrada nueva"
    before, at, error = [f.value for f in fields], 0, ""
    while edit_form(term, title, fields, sorted(folders.values()), before, at, error):
        try:
            item = apply_form(json.loads(json.dumps(old)) if old else {"type": LOGIN, "login": {}}, fields, folders)
            if entry:
                vault.replace(entry.id, item)
                return f"{item['name']} guardada"
            vault.create(item)
            return f"{item['name']} creada"
        except Locked:
            if not open_vault(term, vault):
                return "Sin guardar: la bóveda está cerrada"
        except WrongFolder as e:
            error, at = str(e), [f.label for f in fields].index("Carpeta")
        except Trouble as e:
            error, at = str(e), 0
    return ""


def details(item: dict[str, Any]) -> list[tuple[str, str, bool]]:
    """What an entry has inside: label, value and whether it's hidden at first."""
    rows: list[tuple[str, str, bool]] = []
    login, pay, who = item.get("login") or {}, item.get("card") or {}, item.get("identity") or {}
    if item["type"] == LOGIN:
        rows += [("Usuario", login.get("username") or "", False), ("Contraseña", login.get("password") or "", True)]
        rows += [("Web", u["uri"], False) for u in login.get("uris") or [] if u.get("uri")]
    if pay:
        month, year = pay.get("expMonth") or "", pay.get("expYear") or ""
        rows += [
            ("Titular", pay.get("cardholderName") or "", False), ("Número", pay.get("number") or "", True),
            ("Caduca", f"{month}/{year}" if month or year else "", False), ("CVV", pay.get("code") or "", True),
        ]
    rows += [(k, str(v), False) for k, v in who.items() if v]
    rows += [(f.get("name") or "Campo", str(f.get("value") or ""), f.get("type") == 1) for f in item.get("fields") or []]
    if item.get("notes"):
        rows.append(("Notas", item["notes"], False))
    return [row for row in rows if row[1]]


def main_secret(item: dict[str, Any]) -> tuple[str, str]:
    """What Enter copies, and its name."""
    if item["type"] == LOGIN:
        return (item.get("login") or {}).get("password") or "", "Contraseña"
    if item["type"] == CARD:
        return (item.get("card") or {}).get("number") or "", "Número"
    return item.get("notes") or "", "Nota"


def copy_part(vault: Vault, entry: Entry, part: str) -> str:
    """Copies a part of the entry and says so."""
    if part == "user":
        if not entry.user:
            raise Trouble(f"{entry.name} no tiene usuario")
        copy(entry.user, secret=False)
        return f"Usuario de {entry.name} copiado"
    if part == "code":
        if not entry.has_code:
            raise Trouble(f"{entry.name} no tiene códigos 2FA")
        code, until = vault.code(entry)
        return f"Código de {entry.name} copiado, vale {max(0, int(until - time.time()))} s{copy(code)}"
    text, label = main_secret(vault.item(entry))
    if not text:
        raise Trouble(f"{entry.name} no tiene contraseña" if entry.kind == LOGIN else f"No hay nada que copiar en {entry.name}")
    done = "copiado" if label == "Número" else "copiada"
    return f"{label} de {entry.name} {done}{copy(text)}"


def entry_screen(term: Screen, vault: Vault, entry: Entry, message: Message) -> bool:
    """One entry, with everything in it. True if it changed."""
    if not allowed(term, vault, entry):
        return False
    item, shown, sure = vault.item(entry), False, False
    code, until, last = "", 0.0, time.time()
    while True:
        w = size()[0]
        if entry.has_code and time.time() >= until:
            code, until = vault.code(entry, use=False)
        body = [""]
        for label, value, hidden in details(item):
            text = "••••••••••" if hidden and not shown else value
            lines = [line[i:i + w - 18] for line in text.splitlines() for i in range(0, max(1, len(line)), w - 18)]
            body += [f"{paint('90', fit(label if not i else '', 13))} {line}" for i, line in enumerate(lines[:12])]
        if entry.has_code:
            left = max(0, int(until - time.time()))
            body.append(f"{paint('90', fit('Código', 13))} {code[:3]} {code[3:]}  {paint('33' if left < 6 else '90', f'{left} s')}")
        body.append("")
        login = entry.kind == LOGIN
        keys = [("Intro", "copiar contraseña" if login else "copiar")]
        keys += [("u", "usuario")] if entry.user else []
        keys += [("t", "código")] if entry.has_code else []
        keys += [("w", "abrir web")] if entry.sites else []
        keys += [("v", "ocultar" if shown else "ver"), ("e", "editar"), ("f", "quitar favorita" if entry.favorite else "favorita"), ("x", "borrar"), ("Esc", "volver")]
        note = " · ".join(x for x in (KINDS.get(entry.kind, ""), entry.folder, "★" if entry.favorite else "") if x)
        said: Line = (f"¿Mandar {entry.name} a la papelera? Pulsa x otra vez", "33") if sure else message.line()
        term.draw([*[(row, "raw") for row in card(fit(entry.name, min(width(entry.name), w - 30)), note, body, w)], ("", ""), *options(keys, w), ("", ""), said])
        key = term.press()
        if not key:
            if time.time() - last > LOCK_AFTER:
                return False  # forgotten open, with a password in sight
            continue
        was_sure, sure, last = sure, False, time.time()
        try:
            if key in (ESC, LEFT, CTRL_C, "q"):
                return False
            if key in (ENTER, "c"):
                message.say(copy_part(vault, entry, ""))
            elif key == "u":
                message.say(copy_part(vault, entry, "user"))
            elif key == "t":
                message.say(copy_part(vault, entry, "code"))
            elif key == "w" and entry.sites:
                open_site(entry.sites[0])
            elif key == "v":
                shown = not shown
            elif key == "e":
                if said_now := write_entry(term, vault, entry):
                    message.say(said_now)
                    return True
            elif key == "f":
                vault.favorite(entry)
                message.say(f"{entry.name} ya no es favorita" if entry.favorite else f"{entry.name} es favorita")
                return True
            elif key == "x":
                if was_sure:
                    vault.trash(entry)
                    message.say(f"{entry.name} está en la papelera de Bitwarden")
                    return True
                sure = True
        except Trouble as e:
            message.say(str(e))


def list_lines(found: list[Entry], total: int, query: str, at: int, message: Message) -> list[Line]:
    w, rows = size()
    room = max(3, min(14, rows - 12))
    top = max(0, min(at - room // 2, len(found) - room))
    name_w = min(28, (w - 8) // 2)
    side_w = 14 if w >= 66 else 0
    user_w = w - 8 - name_w - side_w - 1
    body = [f"{paint('36', '›')} {query}{paint('7', ' ')}" + ("" if query else paint("90", " escribe para buscar")), ""]
    for i, e in enumerate(found[top:top + room], top):
        side = e.folder or KINDS.get(e.kind, "")
        name, user = fit(e.name, name_w), fit(e.user or (site(e.sites[0]) if e.sites else ""), user_w)
        star = "★" if e.favorite else " "
        right = fit(side, side_w) if side_w else ""
        if i == at:
            body.append(f"{paint('35', '▌')} {paint('1', name)} {user} {paint('90', right)}{paint('33', star)}")
        else:
            body.append(f"  {name} {paint('90', f'{user} {right}')}{paint('33', star)}")
    if not found:
        body.append(paint("90", f"  No hay nada con «{query[:30]}». Ctrl+N la crea" if query else "  La bóveda está vacía. Ctrl+N crea la primera"))
    # Always as tall, so that nothing jumps while typing.
    body += [""] * (min(room, total) + 2 - len(body))
    count = f"{len(found)} de {total}" if query else str(total)
    keys = [
        ("Intro", "copiar contraseña"), ("Ctrl+U", "usuario"), ("Ctrl+T", "código"), ("Ctrl+O", "web"), ("Tab", "ver"),
        ("Ctrl+N", "nueva"), ("Ctrl+E", "editar"), ("Ctrl+R", "sincronizar"), ("Ctrl+L", "bloquear"), ("Esc", "salir"),
    ]
    return [*[(row, "raw") for row in card("Contraseñas", count, body, w)], ("", ""), *options(keys, w), ("", ""), message.line()]


def menu(query: str = "", new: bool = False) -> int:
    vault, message = Vault(), Message()
    with Screen() as term:
        if not open_vault(term, vault):
            return 0
        term.draw([("Abriendo…", "36")])
        vault.refresh()
        if new:
            message.say(write_entry(term, vault, None))
        entries, at = vault.entries(), 0
        while True:
            found = matching(entries, query)
            at = max(0, min(at, len(found) - 1))
            term.draw(list_lines(found, len(entries), query, at, message))
            key = term.press()
            if not key:
                continue
            entry = found[at] if found else None
            try:
                if key == CTRL_C or (key == ESC and not query):
                    return 0
                if key == ESC:
                    query, at = "", 0
                elif key in (UP, DOWN):
                    at = (at + (1 if key == DOWN else -1)) % max(1, len(found))
                elif key in ("\x1b[5~", "\x1b[6~"):
                    at += 10 if key == "\x1b[6~" else -10
                elif key in BACKSPACES:
                    query, at = query[:-1], 0
                elif key == ctrl("n"):
                    message.say(write_entry(term, vault, None, query if not found else ""))
                    entries = vault.entries()
                elif key == ctrl("r"):
                    term.draw([("Sincronizando…", "36")])
                    vault.sync()
                    entries = vault.entries()
                    message.say("Al día")
                elif key == ctrl("l"):
                    vault.lock()
                    return 0
                elif entry and key in (TAB, RIGHT):
                    if entry_screen(term, vault, entry, message):
                        entries = vault.entries()
                elif entry and key == ENTER:
                    if allowed(term, vault, entry):
                        message.say(copy_part(vault, entry, ""))
                elif entry and key == ctrl("u"):
                    message.say(copy_part(vault, entry, "user"))
                elif entry and key == ctrl("t"):
                    if allowed(term, vault, entry):
                        message.say(copy_part(vault, entry, "code"))
                elif entry and key == ctrl("o"):
                    if not entry.sites:
                        raise Trouble(f"{entry.name} no tiene web")
                    open_site(entry.sites[0])
                    message.say(f"Abriendo {site(entry.sites[0])}")
                elif entry and key == ctrl("e"):
                    if said := write_entry(term, vault, entry):
                        message.say(said)
                        entries = vault.entries()
                elif text := typed(key):
                    query, at = query + text, 0
            except Locked:
                if not open_vault(term, vault):
                    return 0
            except Trouble as e:
                message.say(str(e))


# Without the menu


def ok(text: str) -> None:
    print(f"  {green('✓')} {text}")


def problem(text: str) -> None:
    print(f"  {warn('!')} {text}", file=sys.stderr)


def account(vault: Vault) -> int:
    """The first time, or to change account."""
    print(f"\n  {bold('keys')}  {dim('tu cuenta de Bitwarden')}\n")
    if not sys.stdin.isatty():
        problem("Hay que hacerlo en una terminal")
        return 1
    print(f"  {dim('Dónde está la cuenta: lo dice la web de Bitwarden al entrar.')}")
    where = input(f"  {accent('1')} bitwarden.com   {accent('2')} bitwarden.eu   [1]: ").strip() or "1"
    server = {"1": "https://vault.bitwarden.com", "2": "https://vault.bitwarden.eu"}.get(where, where)
    if not server.startswith("https://"):
        problem("Escribe 1 o 2")
        return 1
    print(f"\n  {dim('Ahora el programa de Bitwarden te pide el correo, la contraseña maestra y el código, si toca.')}\n")
    if not vault.sign_in(server):
        print()
        problem(f"No se ha podido entrar. Para repetirlo: {bold('keys cuenta')}\n")
        return 1
    print()
    ok(f"Lista. {bold('keys')} abre el menú\n")
    return 0


def unlock_here(vault: Vault) -> bool:
    if vault.status() == "unlocked":
        return True
    if not (sys.stdin.isatty() and sys.stdout.isatty()):
        raise Trouble("La bóveda está cerrada: ábrela con «keys»")
    with Screen() as term:
        return open_vault(term, vault)


def quick(name: str, part: str) -> int:
    """`keys github`: copies it if there's no doubt, otherwise opens the menu."""
    vault = Vault()
    if not unlock_here(vault):
        return 1
    vault.refresh()
    found = matching(vault.entries(), name)
    exact = [e for e in found if plain(e.name) == plain(name)]
    chosen = exact if len(exact) == 1 else found
    if not chosen:
        raise Trouble(f"No hay nada con «{name}»")
    if len(chosen) > 1 or chosen[0].reprompt:
        if sys.stdin.isatty() and sys.stdout.isatty():
            return menu(name)
        raise Trouble(f"Hay varias con «{name}»: {', '.join(e.name for e in chosen[:6])}")
    ok(copy_part(vault, chosen[0], part))
    return 0


def main(argv: list[str]) -> int:
    if argv == ["--clear"]:
        return clear_later()
    if argv == ["--serve"]:
        return Vault().serve()
    if argv and argv[0] in ("-h", "--help", "help"):
        print(USAGE)
        return 0
    vault = Vault()
    word = plain(argv[0]) if argv else ""
    if word == "generar" and len(argv) <= 2:
        length = argv[1] if len(argv) == 2 else "20"
        if not length.isdigit() or not 5 <= int(length) <= 128:
            raise Trouble("El largo tiene que ser entre 5 y 128")
        ok(f"Contraseña de {length} caracteres copiada{copy(generate(int(length)))}")
        return 0
    if word == "cuenta" and len(argv) == 1:
        return account(vault)
    try:
        vault.status()
    except NoAccount:
        return account(vault)
    if word == "bloquear" and len(argv) == 1:
        vault.lock()
        ok("Bóveda cerrada")
        return 0
    if word == "sync" and len(argv) == 1:
        if not unlock_here(vault):
            return 1
        vault.sync()
        ok("Al día")
        return 0
    if not argv or word in ("nueva", "nuevo") and len(argv) == 1:
        if sys.stdin.isatty() and sys.stdout.isatty():
            return menu(new=bool(argv))
        print(USAGE)
        return 2
    part = {"usuario": "user", "codigo": "code", "2fa": "code"}.get(plain(argv[-1]), "") if len(argv) > 1 else ""
    return quick(" ".join(argv[:-1] if part else argv), part)


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except NoAccount:
        problem("No hay ninguna cuenta puesta: ejecuta «keys cuenta»")
        sys.exit(1)
    except (Trouble, Locked) as e:
        problem(str(e) or "La bóveda se ha cerrado")
        sys.exit(1)
    except (KeyboardInterrupt, EOFError):
        print()
        sys.exit(130)
