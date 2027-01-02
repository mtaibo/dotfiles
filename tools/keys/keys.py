"""keys: finds, copies, creates and edits the passwords in 1Password, from the terminal."""

import base64
import hashlib
import json
import os
import re
import secrets
import shutil
import string
import subprocess
import sys
import termios
import time
import unicodedata
from dataclasses import dataclass, field
from typing import Any

from cli import green, warn
from tui import Line, Message, Terminal, card, fit, paint, width

MAC = sys.platform == "darwin"
CLEAR_AFTER = 30  # seconds a secret stays in the clipboard
FORGET_AFTER = 600  # seconds an entry stays on screen without a key
SYMBOLS = "!@#$%&*-_=+?"
LOGIN = "LOGIN"
KINDS = {
    LOGIN: "", "PASSWORD": "contraseña", "SECURE_NOTE": "nota", "CREDIT_CARD": "tarjeta", "IDENTITY": "identidad", "SSH_KEY": "clave SSH",
    "API_CREDENTIAL": "clave de API", "DOCUMENT": "documento", "BANK_ACCOUNT": "banco", "SERVER": "servidor", "WIRELESS_ROUTER": "wifi",
}
NO_ACCOUNT = "Falta conectar 1Password. Abre su app con la cuenta iniciada y activa:" + (
    "" if MAC else "\n      Settings > Security > «Unlock using system authentication»"
) + "\n      Settings > Developer > «Integrate with 1Password CLI»"

USAGE = """uso: keys                    abre el menú
     keys <nombre>           copia su contraseña
     keys <nombre> usuario   copia el usuario
     keys <nombre> codigo    copia el código 2FA
     keys nueva              guarda una entrada nueva
     keys generar [largo]    copia una contraseña al azar
     keys bloquear           cierra 1Password en esta terminal"""


class Trouble(Exception):
    """Something the user has to know, already in words."""


class NoAccount(Exception):
    """1Password's app doesn't let `op` in on this computer."""


class Locked(Exception):
    """1Password would have to ask for permission first."""


# The vault. Everything about 1Password is in this class, so that another
# manager only needs one with the same methods.


@dataclass
class Entry:
    id: str
    name: str
    kind: str
    user: str = ""
    sites: list[str] = field(default_factory=list)
    tags: list[str] = field(default_factory=list)
    favorite: bool = False


class Vault:
    """1Password, through `op`, its own program. Its app asks for the fingerprint or the password when it has to."""

    def op(self, *args: str, give: Any = None) -> Any:
        feed: dict[str, Any] = {"stdin": subprocess.DEVNULL} if give is None else {"input": json.dumps(give)}
        try:
            # From the PATH: on Linux, 1Password only trusts the copy the system installs.
            res = subprocess.run(["op", "--format", "json", *args], capture_output=True, text=True, timeout=120, **feed)
        except FileNotFoundError as e:
            raise Trouble("Falta op, el programa de 1Password para la terminal") from e
        except subprocess.TimeoutExpired as e:
            raise Trouble("1Password no responde") from e
        if res.returncode:
            raise self.problem(res.stderr)
        try:
            return json.loads(res.stdout) if res.stdout.strip() else None
        except ValueError as e:
            raise Trouble("No se entiende lo que responde 1Password") from e

    @staticmethod
    def problem(said: str) -> Exception:
        text = re.sub(r"^\[ERROR\] \S+ \S+ ", "", said.strip())
        low = text.lower()
        if "no accounts configured" in low or "no account found" in low:
            return NoAccount()
        if "not signed in" in low or "not currently signed in" in low:
            return Locked()
        if any(w in low for w in ("dismissed", "denied", "authorization timeout")):
            return Trouble("1Password no ha dado permiso")
        if "desktop app" in low:
            return Trouble("Abre la app de 1Password y prueba otra vez")
        return Trouble(text.splitlines()[0] if text else "1Password ha fallado")

    def is_open(self) -> bool:
        """Whether this terminal already has permission, without asking for it."""
        try:
            self.op("whoami")
        except (NoAccount, Locked, Trouble):
            return False
        return True

    def lock(self) -> None:
        if self.is_open():
            self.op("signout", "--all")
            if self.is_open():
                raise Trouble("Sigue abierta en esta terminal: bloquéala en la app de 1Password")

    def entries(self, fresh: bool = False) -> list[Entry]:
        # Without an account, `op` asks to add one straight on the terminal, over the menu, and waits. This only looks.
        if not self.op("account", "list"):
            raise NoAccount
        items = self.op("item", "list", *(["--cache=false"] if fresh else [])) or []
        found = [Entry(
            item["id"], item.get("title") or "(sin nombre)", item["category"],
            # For a login, its user; for the rest it can be part of a card's number or of a note.
            (item.get("additional_information") or "").strip("—") if item["category"] == LOGIN else "",
            [u["href"] for u in sorted(item.get("urls") or [], key=lambda u: not u.get("primary")) if u.get("href")],
            item.get("tags") or [], bool(item.get("favorite")),
        ) for item in items]
        return sorted(found, key=lambda e: (not e.favorite, plain(e.name)))

    def item(self, entry: Entry) -> dict[str, Any]:
        return self.op("item", "get", entry.id, "--reveal")

    def code(self, entry: Entry) -> tuple[str, float]:
        """The current two-step code and when it stops working."""
        return code_in(entry, self.item(entry))

    def create(self, item: dict[str, Any]) -> None:
        self.op("item", "create", "-", give=item)

    def change(self, entry: Entry, flags: list[str], values: list[str]) -> None:
        """Only what changed, and never as a whole item: that would delete its passkey.

        For a moment, other programs of this computer could see the new values.
        """
        if flags or values:
            self.op("item", "edit", entry.id, *flags, *(["--", *values] if values else []))

    def favorite(self, entry: Entry) -> None:
        self.change(entry, [f"--favorite={'false' if entry.favorite else 'true'}"], [])

    def archive(self, entry: Entry) -> None:
        self.op("item", "delete", entry.id, "--archive")


def parts(item: dict[str, Any]) -> list[dict[str, Any]]:
    return item.get("fields") or []


def value(item: dict[str, Any], key: str) -> str:
    """A field by its purpose, which doesn't depend on its name."""
    return next((f.get("value") or "" for f in parts(item) if f.get("purpose") == key), "")


def code_field(item: dict[str, Any]) -> dict[str, Any] | None:
    return next((f for f in parts(item) if f.get("type") == "OTP"), None)


def code_in(entry: Entry, item: dict[str, Any]) -> tuple[str, float]:
    found = code_field(item)
    if not found or not found.get("totp"):
        raise Trouble(f"{entry.name} no tiene códigos 2FA")
    match = re.search(r"[?&]period=([1-9]\d*)", found.get("value") or "")
    period = int(match[1]) if match else 30
    return found["totp"], (time.time() // period + 1) * period


# Small pieces


def plain(text: str) -> str:
    """Lower case and without accents, to search and sort."""
    return "".join(c for c in unicodedata.normalize("NFD", text.lower()) if not unicodedata.combining(c))


def site(uri: str) -> str:
    return uri.split("://")[-1].split("/")[0].removeprefix("www.")


def kind_of(entry: Entry) -> str:
    return KINDS.get(entry.kind, entry.kind.replace("_", " ").lower())


def matching(entries: list[Entry], query: str) -> list[Entry]:
    """The ones with every word somewhere; first those whose name starts with it."""
    words = plain(query).split()
    if not words:
        return entries

    def text(e: Entry) -> str:
        return plain(" ".join([e.name, e.user, *e.tags, *map(site, e.sites)]))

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


@dataclass
class Field:
    label: str
    value: str = ""
    hidden: bool = False


def edit_form(term: Screen, title: str, fields: list[Field], tags: list[str], before: list[str], at: int = 0, error: str = "") -> bool:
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
        if fields[at].label == "Etiquetas":
            hint = "Separadas por comas. Hay: " + (", ".join(tags) or "ninguna")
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


def form_fields(item: dict[str, Any] | None, name: str = "") -> list[Field]:
    old = item or {}
    fields = [Field("Nombre", old.get("title") or name)]
    if item is None or item["category"] == LOGIN:
        urls = sorted(old.get("urls") or [], key=lambda u: not u.get("primary"))
        fields += [
            Field("Usuario", value(old, "USERNAME")),
            Field("Contraseña", value(old, "PASSWORD"), hidden=True),
            Field("Web", urls[0].get("href") or "" if urls else ""),
            Field("Clave 2FA", (code_field(old) or {}).get("value") or "", hidden=True),
        ]
    fields.append(Field("Etiquetas", ", ".join(old.get("tags") or [])))
    notes = value(old, "NOTES")
    if "\n" not in notes:
        # Longer ones are left as they are: this form only has lines.
        fields.append(Field("Notas", notes))
    return fields


def written(fields: list[Field]) -> dict[str, str]:
    return {f.label: f.value if f.label == "Contraseña" else f.value.strip() for f in fields}


def split_tags(text: str) -> list[str]:
    return [t.strip() for t in text.split(",") if t.strip()]


def new_item(values: dict[str, str]) -> dict[str, Any]:
    item: dict[str, Any] = {
        "title": values["Nombre"], "category": LOGIN, "tags": split_tags(values["Etiquetas"]),
        "fields": [
            {"id": "username", "type": "STRING", "purpose": "USERNAME", "label": "username", "value": values["Usuario"]},
            {"id": "password", "type": "CONCEALED", "purpose": "PASSWORD", "label": "password", "value": values["Contraseña"]},
            {"id": "notesPlain", "type": "STRING", "purpose": "NOTES", "label": "notesPlain", "value": values["Notas"]},
        ],
    }
    if values["Web"]:
        item["urls"] = [{"primary": True, "href": values["Web"]}]
    if values["Clave 2FA"]:
        item["fields"].append({"id": "one-time password", "type": "OTP", "label": "one-time password", "value": values["Clave 2FA"]})
    return item


def changes(item: dict[str, Any], before: dict[str, str], after: dict[str, str]) -> tuple[list[str], list[str]]:
    """What was changed in the form, as `op item edit` wants it: flags and fields."""
    new = {k: v for k, v in after.items() if v != before[k]}
    flags = [f"--{flag}={new[label]}" for label, flag in (("Nombre", "title"), ("Web", "url")) if label in new]
    if "Etiquetas" in new:
        flags.append(f"--tags={','.join(split_tags(new['Etiquetas']))}")
    values = [f"{name}={new[label]}" for label, name in (("Usuario", "username"), ("Contraseña", "password"), ("Notas", "notesPlain")) if label in new]
    if "Clave 2FA" in new:
        old = code_field(item)
        # A field is called by its section and its name, with these characters escaped.
        names = [(old.get("section") or {}).get("label") or "", old.get("label") or old["id"]] if old else ["one-time password"]
        name = ".".join(re.sub(r"([\\.=])", r"\\\1", n) for n in names if n)
        values.append(f"{name}[otp]={new['Clave 2FA']}" if new["Clave 2FA"] else f"{name}[delete]")
    return flags, values


def write_entry(term: Screen, vault: Vault, entry: Entry | None, tags: list[str], name: str = "") -> str:
    """Creates an entry, or edits one. Returns what to tell the user."""
    old = vault.item(entry) if entry else None
    fields = form_fields(old, name)
    title = f"Editar {entry.name}" if entry else "Entrada nueva"
    first, before, error = written(fields), [f.value for f in fields], ""
    while edit_form(term, title, fields, tags, before, 0, error):
        now = written(fields)
        term.draw([("Guardando…", "36")])
        try:
            if entry and old:
                vault.change(entry, *changes(old, first, now))
                return f"{now['Nombre']} guardada"
            vault.create(new_item(now))
            return f"{now['Nombre']} creada"
        except Trouble as e:
            error = str(e)
    return ""


NAMES = {"USERNAME": "Usuario", "PASSWORD": "Contraseña", "NOTES": "Notas"}


def details(item: dict[str, Any]) -> list[tuple[str, str, bool]]:
    """What an entry has inside: label, value and whether it's hidden at first."""
    rows: list[tuple[str, str, bool]] = []
    for f in parts(item):
        if f.get("type") != "OTP" and f.get("purpose") != "NOTES":
            hidden = f.get("type") in ("CONCEALED", "CREDIT_CARD_NUMBER", "SSHKEY")
            rows.append((NAMES.get(f.get("purpose") or "") or f.get("label") or "Campo", str(f.get("value") or ""), hidden))
    rows += [("Web", u["href"], False) for u in item.get("urls") or [] if u.get("href")]
    # Notes can be all there is, and then they are the secret.
    rows.append(("Notas", value(item, "NOTES"), item["category"] == "SECURE_NOTE"))
    return [row for row in rows if row[1]]


def main_secret(item: dict[str, Any]) -> tuple[str, str]:
    """What Enter copies, and its name."""
    if item["category"] in (LOGIN, "PASSWORD"):
        return value(item, "PASSWORD"), "Contraseña"
    if item["category"] == "CREDIT_CARD":
        return next((f.get("value") or "" for f in parts(item) if f.get("type") == "CREDIT_CARD_NUMBER" or f["id"] == "ccnum"), ""), "Número"
    if item["category"] != "SECURE_NOTE":
        for label, text, hidden in details(item):
            if hidden:
                return text, label
    return value(item, "NOTES"), "Nota"


def copy_part(vault: Vault, entry: Entry, part: str) -> str:
    """Copies a part of the entry and says so."""
    if part == "user":
        if not entry.user:
            raise Trouble(f"{entry.name} no tiene usuario")
        copy(entry.user, secret=False)
        return f"Usuario de {entry.name} copiado"
    if part == "code":
        code, until = vault.code(entry)
        return f"Código de {entry.name} copiado, vale {max(0, int(until - time.time()))} s{copy(code)}"
    text, label = main_secret(vault.item(entry))
    if not text:
        raise Trouble(f"{entry.name} no tiene contraseña" if entry.kind == LOGIN else f"No hay nada que copiar en {entry.name}")
    return f"{label} de {entry.name}: en el portapapeles{copy(text)}"


def entry_screen(term: Screen, vault: Vault, entry: Entry, tags: list[str], message: Message) -> bool:
    """One entry, with everything in it. True if it changed."""
    term.draw([("Abriendo…", "36")])
    item, shown, sure = vault.item(entry), False, False
    has_code, last = code_field(item) is not None, time.time()
    code, until = code_in(entry, item) if has_code else ("", 0.0)
    while True:
        w = size()[0]
        if has_code and time.time() >= until:
            code, until = vault.code(entry)
        body = [""]
        for label, value, hidden in details(item):
            text = "••••••••••" if hidden and not shown else value
            lines = [line[i:i + w - 18] for line in text.splitlines() for i in range(0, max(1, len(line)), w - 18)]
            body += [f"{paint('90', fit(label if not i else '', 13))} {line}" for i, line in enumerate(lines[:12])]
        if has_code:
            left = max(0, int(until - time.time()))
            body.append(f"{paint('90', fit('Código', 13))} {code[:3]} {code[3:]}  {paint('33' if left < 6 else '90', f'{left} s')}")
        body.append("")
        login = entry.kind == LOGIN
        keys = [("Intro", "copiar contraseña" if login else "copiar")]
        keys += [("u", "usuario")] if entry.user else []
        keys += [("t", "código")] if has_code else []
        keys += [("w", "abrir web")] if entry.sites else []
        keys += [("v", "ocultar" if shown else "ver"), ("e", "editar"), ("f", "quitar favorita" if entry.favorite else "favorita"), ("x", "archivar"), ("Esc", "volver")]
        note = " · ".join(x for x in (kind_of(entry), ", ".join(entry.tags), "★" if entry.favorite else "") if x)
        said: Line = (f"¿Archivar {entry.name}? Pulsa x otra vez", "33") if sure else message.line()
        term.draw([*[(row, "raw") for row in card(fit(entry.name, min(width(entry.name), w - 30)), note, body, w)], ("", ""), *options(keys, w), ("", ""), said])
        key = term.press()
        if not key:
            if time.time() - last > FORGET_AFTER:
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
                if said_now := write_entry(term, vault, entry, tags):
                    message.say(said_now)
                    return True
            elif key == "f":
                vault.favorite(entry)
                message.say(f"{entry.name} ya no es favorita" if entry.favorite else f"{entry.name} es favorita")
                return True
            elif key == "x":
                if was_sure:
                    vault.archive(entry)
                    message.say(f"{entry.name} está en el archivo de 1Password")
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
        side = ", ".join(e.tags) or kind_of(e)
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
        ("Ctrl+N", "nueva"), ("Ctrl+E", "editar"), ("Ctrl+R", "actualizar"), ("Ctrl+L", "bloquear"), ("Esc", "salir"),
    ]
    return [*[(row, "raw") for row in card("Contraseñas", count, body, w)], ("", ""), *options(keys, w), ("", ""), message.line()]


def all_tags(entries: list[Entry]) -> list[str]:
    return sorted({t for e in entries for t in e.tags}, key=plain)


def menu(query: str = "", new: bool = False) -> int:
    vault, message = Vault(), Message()
    with Screen() as term:
        term.draw([("Abriendo…", "36"), ("Si 1Password pide permiso, dáselo", "90")])
        entries, at = vault.entries(), 0
        if new:
            message.say(write_entry(term, vault, None, all_tags(entries)))
            entries = vault.entries()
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
                    message.say(write_entry(term, vault, None, all_tags(entries), query if not found else ""))
                    entries = vault.entries()
                elif key == ctrl("r"):
                    term.draw([("Actualizando…", "36")])
                    entries = vault.entries(fresh=True)
                    message.say("Al día")
                elif key == ctrl("l"):
                    vault.lock()
                    return 0
                elif entry and key in (TAB, RIGHT):
                    if entry_screen(term, vault, entry, all_tags(entries), message):
                        entries = vault.entries()
                elif entry and key == ENTER:
                    message.say(copy_part(vault, entry, ""))
                elif entry and key == ctrl("u"):
                    message.say(copy_part(vault, entry, "user"))
                elif entry and key == ctrl("t"):
                    message.say(copy_part(vault, entry, "code"))
                elif entry and key == ctrl("o"):
                    if not entry.sites:
                        raise Trouble(f"{entry.name} no tiene web")
                    open_site(entry.sites[0])
                    message.say(f"Abriendo {site(entry.sites[0])}")
                elif entry and key == ctrl("e"):
                    if said := write_entry(term, vault, entry, all_tags(entries)):
                        message.say(said)
                        entries = vault.entries()
                elif text := typed(key):
                    query, at = query + text, 0
            except Trouble as e:
                message.say(str(e))


# Without the menu


def ok(text: str) -> None:
    print(f"  {green('✓')} {text}")


def problem(text: str) -> None:
    print(f"  {warn('!')} {text}", file=sys.stderr)


def quick(name: str, part: str) -> int:
    """`keys github`: copies it if there's no doubt, otherwise opens the menu."""
    vault = Vault()
    found = matching(vault.entries(), name)
    exact = [e for e in found if plain(e.name) == plain(name)]
    chosen = exact if len(exact) == 1 else found
    if not chosen:
        raise Trouble(f"No hay nada con «{name}»")
    if len(chosen) > 1:
        if sys.stdin.isatty() and sys.stdout.isatty():
            return menu(name)
        raise Trouble(f"Hay varias con «{name}»: {', '.join(e.name for e in chosen[:6])}")
    ok(copy_part(vault, chosen[0], part))
    return 0


def hand_code(name: str) -> int:
    """`keys --code tpcloud`: prints the two-step code for another program to fill in.

    It never asks for anything: only if this terminal already has permission and there's a single login it can be.
    """
    vault = Vault()
    if not vault.is_open():
        raise Locked
    found = [e for e in matching(vault.entries(), name) if e.kind == LOGIN]
    exact = [e for e in found if plain(e.name) == plain(name)]
    chosen = exact if len(exact) == 1 else found
    if len(chosen) != 1:
        raise Trouble(f"{'Hay varias' if chosen else 'No hay ninguna'} con «{name}»")
    print(vault.code(chosen[0])[0])
    return 0


def main(argv: list[str]) -> int:
    if argv == ["--clear"]:
        return clear_later()
    if len(argv) == 2 and argv[0] == "--code":
        return hand_code(argv[1])
    if argv and argv[0] in ("-h", "--help", "help"):
        print(USAGE)
        return 0
    word = plain(argv[0]) if argv else ""
    if word == "generar" and len(argv) <= 2:
        length = argv[1] if len(argv) == 2 else "20"
        if not length.isdigit() or not 5 <= int(length) <= 128:
            raise Trouble("El largo tiene que ser entre 5 y 128")
        ok(f"Contraseña de {length} caracteres copiada{copy(generate(int(length)))}")
        return 0
    if word == "bloquear" and len(argv) == 1:
        Vault().lock()
        ok("1Password cerrado en esta terminal")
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
        problem(NO_ACCOUNT)
        sys.exit(1)
    except (Trouble, Locked) as e:
        problem(str(e) or "1Password está cerrado en esta terminal: ábrelo con «keys»")
        sys.exit(1)
    except (KeyboardInterrupt, EOFError):
        print()
        sys.exit(130)
