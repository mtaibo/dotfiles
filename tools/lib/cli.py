"""Pieces shared by the commands that print their progress (dotfiles, desktop, help): colours and a spinner."""

import shutil
import sys
import threading
import time

IS_TTY = sys.stdout.isatty()
SPINNER_FRAMES = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"


def paint(code: str, text: str) -> str:
    return f"\x1b[{code}m{text}\x1b[0m" if IS_TTY else text


def accent(text: str) -> str:
    return paint("38;5;75", text)


def green(text: str) -> str:
    return paint("38;5;114", text)


def warn(text: str) -> str:
    return paint("38;5;215", text)


def dim(text: str) -> str:
    # Grey rather than faint, which some terminals (Termius) draw as plain white.
    return paint("90", text)


def track(text: str) -> str:
    return paint("2;90", text)


def bold(text: str) -> str:
    return paint("1", text)


def fmt_seconds(seconds: float) -> str:
    if seconds < 60:
        return f"{seconds:.1f} s"
    return f"{int(seconds) // 60} m {int(seconds) % 60} s"


class Spinner:
    """One step in progress; with the seconds it usually takes, it also draws a bar."""

    def __init__(self, label: str, expected: float = 0):
        self._label = label
        self._expected = expected
        self._stop = threading.Event()
        self._start = time.monotonic()
        self._thread = threading.Thread(target=self._run, daemon=True)

    def start(self) -> "Spinner":
        if IS_TTY:
            self._thread.start()
        else:
            print(f"  {accent('›')} {self._label}", flush=True)
        return self

    def _bar(self, elapsed: float) -> str:
        # Two spaces, spinner, label, percentage and time have to fit in one line.
        size = min(22, shutil.get_terminal_size().columns - len(self._label) - 23)
        if not self._expected or size < 4:
            return ""
        # Past its usual time it creeps towards the end instead of claiming to be done.
        share = elapsed / self._expected
        share = share * 0.9 if share < 1 else 1 - 0.1 / share
        filled = int(share * size)
        return f"{accent('━' * filled)}{track('━' * (size - filled))}  {int(share * 100):>2} %  "

    def _run(self) -> None:
        i = 0
        while not self._stop.is_set():
            elapsed = time.monotonic() - self._start
            frame = accent(SPINNER_FRAMES[i % len(SPINNER_FRAMES)])
            sys.stdout.write(f"\r\x1b[2K  {frame} {self._label}  {self._bar(elapsed)}{dim(fmt_seconds(elapsed))}")
            sys.stdout.flush()
            i += 1
            self._stop.wait(0.08)

    def finish(self, ok: bool, message: str) -> float:
        elapsed = time.monotonic() - self._start
        self._stop.set()
        if IS_TTY:
            self._thread.join(timeout=1.0)
            sys.stdout.write("\r\x1b[2K")
        sym = green("✓") if ok else warn("!")
        print(f"  {sym} {message}  {dim(f'({fmt_seconds(elapsed)})')}")
        sys.stdout.flush()
        return elapsed
