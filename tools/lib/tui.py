"""Pieces shared by the menu commands (mac, crc): a centred full-screen menu and quiet subprocesses."""

import os
import re
import select
import shutil
import subprocess
import sys
import termios
import time
import tty
import unicodedata

# (plain text, style): "title", "key" for options written as "[1] …", or an SGR code.
# "raw" is for text that already carries its colours and fits the screen.
Line = tuple[str, str]

ANSI_RE = re.compile(r"\x1b\[[0-9;]*m")


def paint(code: str, text: str) -> str:
    return f"\x1b[{code}m{text}\x1b[0m"


def width(text: str) -> int:
    return sum(0 if unicodedata.combining(c) else 2 if unicodedata.east_asian_width(c) in "WF" else 1 for c in ANSI_RE.sub("", text))


def fit(text: str, size: int) -> str:
    """Plain text cut or padded to exactly `size` columns."""
    if width(text) > size:
        while text and width(text) > size - 1:
            text = text[:-1]
        text = text.rstrip() + "…" if size > 0 else ""
    return text + " " * (size - width(text))


def card(title: str, note: str, body: list[str], w: int) -> list[str]:
    """Rounded box with its title and a grey note on the top edge, like `status`. The body may carry colours."""
    line = "─" * max(0, w - width(title) - width(note) - (8 if note else 6))
    top = f"{paint('90', '╭─')} {paint('1', title)} {paint('90', line + (f' {note} ' if note else '') + '─╮')}"
    rows = [f"{paint('90', '│')} {row}{' ' * (w - 4 - width(row))} {paint('90', '│')}" for row in body]
    return [top, *rows, paint("90", "╰" + "─" * (w - 2) + "╯")]


def run(cmd: list[str], timeout: float = 15, env: dict[str, str] | None = None) -> tuple[int, str, str]:
    try:
        res = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, text=True, errors="replace", timeout=timeout, env=env)
        return res.returncode, res.stdout, res.stderr
    except (OSError, subprocess.TimeoutExpired) as e:
        return 1, "", str(e)


def last_line(text: str) -> str:
    lines = [line.strip() for line in text.splitlines() if line.strip()]
    return lines[-1] if lines else ""


def ssh_options(key: str = "~/.ssh/tphome") -> list[str]:
    return ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-o", "IdentitiesOnly=yes", "-o", "StrictHostKeyChecking=accept-new", "-i", os.path.expanduser(key)]


def ssh_open(host: str, command: str, options: list[str] | None = None) -> tuple[int, bool]:
    """Runs something full screen on another computer. Returns its exit code and whether the connection was cut."""
    start = time.monotonic()
    cmd = ["ssh", "-qt", "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=3", *(ssh_options() if options is None else options), host, *([command] if command else [])]
    code = subprocess.run(cmd).returncode
    # A computer that refuses the terminal does it at once, with the same code as a lost connection.
    cut = code == 255 and time.monotonic() - start > 4
    if cut:
        # Nobody put the terminal back.
        sys.stdout.write("\x1b[?2026l\x1b[?1000l\x1b[?1002l\x1b[?1003l\x1b[?1006l\x1b[?2004l\x1b[?7h\x1b[?25h\x1b[?1049l")
        sys.stdout.flush()
    return code, cut


def fmt_duration(seconds: float) -> str:
    minutes = int(seconds) // 60
    days, hours, minutes = minutes // 1440, minutes % 1440 // 60, minutes % 60
    if days:
        return f"{days} d {hours} h"
    return f"{hours} h {minutes} min" if hours else f"{minutes} min"


def layout(lines: list[Line], cols: int, rows: int) -> str:
    if len(lines) > rows:
        # A phone with its keyboard open: the gaps go first.
        lines = [line for line in lines if line[0]]
    cut = [(text if style == "raw" or len(text) <= cols else text[:max(0, cols - 1)] + "…", style) for text, style in lines][:rows]
    left = max(0, (cols - max((width(text) for text, _ in cut), default=0)) // 2)
    top = (rows - len(cut)) // 2
    out = ["\x1b[2J"]
    for i, (text, style) in enumerate(cut):
        x = (cols - len(text)) // 2 if style == "title" else left
        out.append(f"\x1b[{top + i + 1};{x + 1}H")
        if style == "title":
            out.append(f"\x1b[1m{text}\x1b[0m")
        elif style == "key":
            out.append(f"\x1b[1;35m{text[:3]}\x1b[0m{text[3:]}")
        elif style == "raw":
            out.append(text)
        elif text:
            out.append(f"\x1b[{style}m{text}\x1b[0m")
    return "".join(out)


class Message:
    """A line that goes away on its own."""

    def __init__(self) -> None:
        self.text, self.at = "", 0.0

    def say(self, text: str) -> None:
        self.text, self.at = text, time.monotonic()

    def line(self) -> Line:
        if self.text and time.monotonic() - self.at > 12:
            self.text = ""
        return self.text, "36"


class Terminal:
    """Full screen while inside `with`; always leaves the terminal as it was."""

    def __enter__(self) -> "Terminal":
        self.fd = sys.stdin.fileno()
        self.saved = termios.tcgetattr(self.fd)
        self.drawn: tuple | None = None
        tty.setcbreak(self.fd)
        sys.stdout.write("\x1b[?1049h\x1b[?25l")
        return self

    def __exit__(self, *_: object) -> None:
        sys.stdout.write("\x1b[?25h\x1b[?1049l")
        sys.stdout.flush()
        termios.tcsetattr(self.fd, termios.TCSADRAIN, self.saved)

    def draw(self, lines: list[Line]) -> None:
        size = shutil.get_terminal_size()
        if (lines, size) != self.drawn:
            sys.stdout.write(layout(lines, size.columns, size.lines))
            sys.stdout.flush()
            self.drawn = (lines, size)

    def read(self, timeout: float = 0.25) -> str | None:
        """What was typed, as it came, None if nothing was."""
        if not select.select([self.fd], [], [], timeout)[0]:
            return None
        return os.read(self.fd, 32).decode(errors="ignore")

    def key(self, timeout: float = 0.25) -> str | None:
        """The key pressed, "q" for anything that means leaving, None if there was none."""
        key = self.read(timeout)
        if key is None:
            return None
        key = key.lower()
        return "q" if key in ("", "\x1b", "\x03", "\x04") else key
