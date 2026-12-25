"""Dotfiles CLI: clean, TPCloud-styled update, version and log commands."""

import json
import os
import re
import signal
import subprocess
import sys
import threading
import time
from pathlib import Path

# Injected by modules/home/dotfiles-cli.nix at build time.
INSTALLED_VERSION = "@version@"
INSTALLED_REV = "@rev@"
HOST_KIND = "@hostKind@"  # "darwin" | "nixos" | "tphome"
HOST_NAME = "@hostName@"
SYSTEM_ARCH = "@system@"
REPO_PATH = Path(os.path.expanduser("@repoPath@"))
FLAKE_ATTR = "@flakeAttr@"

STATE_DIR = Path(os.environ.get("XDG_STATE_HOME", os.path.expanduser("~/.local/state"))) / "dotfiles"
LAST_UPDATE_FILE = STATE_DIR / "last-update"
HISTORY_FILE = STATE_DIR / "timings.json"
LOG_FILE = Path("/tmp/dotfiles-update.log")

IS_TTY = sys.stdout.isatty()
SPINNER_FRAMES = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"
BAR_WIDTH = 22

# Ordered stages per host kind (fetch & build are inserted dynamically when Nix reports them).
HOST_STAGES = {
    "darwin": ["eval", "system", "home", "apps"],
    "nixos": ["eval", "system", "home"],
    "tphome": ["eval", "home"],
}

DEFAULT_PHASES = {
    "darwin": {"eval": 6.0, "system": 2.5, "home": 5.0, "apps": 4.5, "sec_per_fetch": 0.15, "sec_per_build": 2.5},
    "nixos": {"eval": 8.0, "system": 6.0, "home": 4.0, "sec_per_fetch": 0.15, "sec_per_build": 3.0},
    "tphome": {"eval": 6.0, "home": 5.0, "sec_per_fetch": 0.25, "sec_per_build": 4.0},
}


def paint(code: str, text: str) -> str:
    return f"\x1b[{code}m{text}\x1b[0m" if IS_TTY else text


def accent(text: str) -> str:
    return paint("38;5;75", text)


def green(text: str) -> str:
    return paint("38;5;114", text)


def warn(text: str) -> str:
    return paint("38;5;215", text)


def dim(text: str) -> str:
    return paint("2", text)


def bold(text: str) -> str:
    return paint("1", text)


def git_out(args: list[str]) -> str:
    try:
        res = subprocess.run(
            ["git", "-C", str(REPO_PATH), *args],
            capture_output=True,
            text=True,
            timeout=5,
        )
        return res.stdout.strip() if res.returncode == 0 else ""
    except Exception:
        return ""


def repo_version() -> str:
    vf = REPO_PATH / "VERSION"
    if vf.is_file():
        return vf.read_text(encoding="utf-8").strip()
    return INSTALLED_VERSION


def repo_rev() -> str:
    return git_out(["rev-parse", "--short", "HEAD"]) or "unknown"


def repo_dirty() -> bool:
    return bool(git_out(["status", "--porcelain"]))


def commits_between(old_rev: str, new_rev: str) -> int | None:
    clean_old = old_rev.removesuffix("-dirty")
    if not clean_old or clean_old in ("dev", "unknown") or clean_old == new_rev:
        return 0 if clean_old == new_rev else None
    out = git_out(["rev-list", "--count", f"{clean_old}..{new_rev}"])
    return int(out) if out.isdigit() else None


def active_specialisation() -> str | None:
    p = Path("/etc/specialisation")
    if p.is_file():
        val = p.read_text(encoding="utf-8").strip()
        if val:
            return val
    return None


def ago(ts: int) -> str:
    s = max(0, int(time.time()) - ts)
    if s < 60:
        return f"{s} s ago"
    if s < 3600:
        return f"{s // 60} min ago"
    if s < 86400:
        return f"{s // 3600} h {(s % 3600) // 60} min ago"
    return f"{s // 86400} d {(s % 86400) // 3600} h ago"


def fmt_duration(seconds: float) -> str:
    if seconds < 60:
        return f"{seconds:.1f} s"
    mins = int(seconds) // 60
    rem = int(seconds) % 60
    return f"{mins} m {rem} s"


def fmt_eta(seconds: float) -> str:
    s = max(1, int(round(seconds)))
    if s < 60:
        return f"~{s} s left"
    mins = s // 60
    rem = s % 60
    return f"~{mins} m {rem} s left" if rem else f"~{mins} m left"


def load_timings() -> tuple[dict[str, float], bool]:
    """Return (phase estimates, calibrated) learned from past runs on this host."""
    base = dict(DEFAULT_PHASES.get(HOST_KIND, DEFAULT_PHASES["darwin"]))
    try:
        data = json.loads(HISTORY_FILE.read_text(encoding="utf-8"))
        phases = data.get("phases")
        if isinstance(phases, dict) and phases:
            for k, v in phases.items():
                if isinstance(v, (int, float)) and v > 0:
                    base[k] = float(v)
            return base, True
    except Exception:
        pass
    return base, False


def save_timings(measured: dict[str, float]) -> None:
    """Update per-phase exponential moving averages for this host."""
    try:
        STATE_DIR.mkdir(parents=True, exist_ok=True)
        prev: dict[str, float] = {}
        if HISTORY_FILE.is_file():
            data = json.loads(HISTORY_FILE.read_text(encoding="utf-8"))
            if isinstance(data.get("phases"), dict):
                prev = {k: float(v) for k, v in data["phases"].items() if isinstance(v, (int, float)) and v > 0}
        alpha = 0.5
        merged = dict(prev)
        for k, v in measured.items():
            if v <= 0:
                continue
            merged[k] = round(prev[k] * (1.0 - alpha) + v * alpha, 2) if k in prev else round(v, 2)
        HISTORY_FILE.write_text(json.dumps({"phases": merged}, indent=2) + "\n", encoding="utf-8")
    except Exception:
        pass


class Spinner:
    """Simple spinner for short steps like git pull."""

    def __init__(self, label: str):
        self._label = label
        self._stop = threading.Event()
        self._start = time.monotonic()
        self._thread = threading.Thread(target=self._run, daemon=True)

    def start(self) -> "Spinner":
        if IS_TTY:
            self._thread.start()
        else:
            print(f"  {accent('›')} {self._label}")
        return self

    def _run(self) -> None:
        i = 0
        while not self._stop.is_set():
            elapsed = time.monotonic() - self._start
            frame = accent(SPINNER_FRAMES[i % len(SPINNER_FRAMES)])
            sys.stdout.write(f"\r\x1b[2K  {frame} {self._label}  {dim(fmt_duration(elapsed))}")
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
        print(f"  {sym} {message}  {dim(f'({fmt_duration(elapsed)})')}")
        sys.stdout.flush()
        return elapsed


class ProgressBar:
    """Per-phase calibrated progress bar with live Nix fetch/build ETA."""

    def __init__(self, estimates: dict[str, float], calibrated: bool):
        self._est = estimates
        self._calibrated = calibrated
        self._stages = list(HOST_STAGES.get(HOST_KIND, HOST_STAGES["darwin"]))
        self._stage = "eval"
        self._label = "Evaluating configuration…"
        self._start = time.monotonic()
        self._stage_start = self._start
        self._measured: dict[str, float] = {}
        self._shown = 0.0

        # Live fetch / build counters reported by Nix
        self._total_fetches = 0
        self._done_fetches = 0
        self._fetch_start: float | None = None
        self._total_builds = 0
        self._done_builds = 0
        self._build_start: float | None = None

        self._lock = threading.Lock()
        self._stop = threading.Event()
        self._thread = threading.Thread(target=self._run, daemon=True)

    def start(self) -> "ProgressBar":
        if IS_TTY:
            self._thread.start()
        else:
            print(f"  {accent('›')} {self._label}")
        return self

    def _enter(self, stage: str, label: str) -> None:
        now = time.monotonic()
        if stage != self._stage:
            dur = now - self._stage_start
            if self._stage in ("eval", "system", "home", "apps") and dur > 0.05:
                self._measured[self._stage] = self._measured.get(self._stage, 0.0) + dur
            self._stage = stage
            self._stage_start = now
        self._label = label

    def feed(self, raw_line: str) -> None:
        line = strip_ansi(raw_line)
        low = line.lower()

        with self._lock:
            m_fetch = re.search(r"these (\d+) paths? will be fetched", low)
            if m_fetch:
                self._total_fetches = int(m_fetch.group(1))
                self._done_fetches = 0
                self._fetch_start = time.monotonic()
                self._enter("fetch", f"Fetching packages (0/{self._total_fetches})")
                return

            m_build = re.search(r"these (\d+) derivations? will be built", low)
            if m_build:
                self._total_builds = int(m_build.group(1))
                self._done_builds = 0
                self._build_start = time.monotonic()
                if self._stage != "fetch":
                    self._enter("build", f"Building derivations (0/{self._total_builds})")
                return

            if "copying path '" in low:
                self._done_fetches += 1
                if self._fetch_start is None:
                    self._fetch_start = time.monotonic()
                lbl = (
                    f"Fetching packages ({self._done_fetches}/{self._total_fetches})"
                    if self._total_fetches > 0
                    else f"Fetching packages ({self._done_fetches})"
                )
                self._enter("fetch", lbl)
                return

            if re.match(r"^\s*building '/nix/store/", low):
                self._done_builds += 1
                if self._build_start is None:
                    self._build_start = time.monotonic()
                lbl = (
                    f"Building derivations ({self._done_builds}/{self._total_builds})"
                    if self._total_builds > 0
                    else f"Building derivations ({self._done_builds})"
                )
                self._enter("build", lbl)
                return

            if "setting up /applications/nix apps" in low or "activating the configuration" in low:
                self._enter("system", "Activating system…")
            elif "setting up /etc" in low or "setting up launchd" in low:
                self._enter("system", "Configuring services…")
            elif "activating home-manager" in low or "starting home manager activation" in low:
                self._enter("home", "Activating Home Manager…")
            elif "activating copyapps" in low or "setting up ~/applications/home manager apps" in low:
                self._enter("apps" if "apps" in self._stages else "home", "Installing user apps…")
            elif "activating linkgeneration" in low or "creating home file links" in low:
                self._enter("apps" if "apps" in self._stages else "home", "Linking configs…")
            elif "reloading the following units" in low or "starting the following units" in low:
                self._enter("home", "Restarting services…")

    def _remaining_seconds(self, now: float) -> float:
        stage = self._stage
        stage_elapsed = now - self._stage_start
        rem = 0.0

        # Remaining work in current stage
        if stage == "fetch":
            if self._total_fetches > 0 and self._done_fetches > 0 and self._fetch_start:
                rate = (now - self._fetch_start) / self._done_fetches
                rem += max(0, self._total_fetches - self._done_fetches) * rate
            else:
                rem += max(1.0, self._total_fetches * self._est.get("sec_per_fetch", 0.15))
            if self._total_builds > self._done_builds:
                rem += (self._total_builds - self._done_builds) * self._est.get("sec_per_build", 2.5)
            upcoming = [s for s in self._stages if s != "eval"]
        elif stage == "build":
            if self._total_builds > 0 and self._done_builds > 1 and self._build_start:
                rate = (now - self._build_start) / (self._done_builds - 1)
                rem += max(0, self._total_builds - self._done_builds + 1) * rate
            else:
                rem += max(1.0, max(1, self._total_builds - self._done_builds + 1) * self._est.get("sec_per_build", 2.5))
            upcoming = [s for s in self._stages if s != "eval"]
        else:
            est = self._est.get(stage, 4.0)
            if stage_elapsed < est:
                rem += est - stage_elapsed
            else:
                # Stage ran past its usual time: keep a small decaying tail instead of 0
                over = stage_elapsed - est
                rem += max(0.8, (est * 0.25) / (1.0 + over / max(2.0, est)))
            idx = self._stages.index(stage) if stage in self._stages else 0
            upcoming = self._stages[idx + 1 :]

        for s in upcoming:
            rem += self._est.get(s, 3.0)
        return rem

    def _compute(self) -> tuple[str, float, float, float | None]:
        now = time.monotonic()
        elapsed = now - self._start
        with self._lock:
            label = self._label
            rem = self._remaining_seconds(now)
            has_live_work = (self._total_fetches + self._total_builds) > 0

        total = elapsed + rem
        raw_pct = min(0.98, elapsed / total) if total > 0 else 0.0
        # Smooth forward-only movement (never jumps backwards)
        self._shown = max(self._shown, self._shown + (raw_pct - self._shown) * 0.35)
        pct = min(0.98, self._shown)

        show_eta = self._calibrated or has_live_work
        eta = rem if (show_eta and rem >= 0.8) else None
        return label, pct, elapsed, eta

    def _render_bar(self, pct: float) -> str:
        filled = max(0, min(BAR_WIDTH, int(round(pct * BAR_WIDTH))))
        return accent("━" * filled) + dim("━" * (BAR_WIDTH - filled))

    def _run(self) -> None:
        i = 0
        while not self._stop.is_set():
            label, pct, elapsed, eta = self._compute()
            frame = accent(SPINNER_FRAMES[i % len(SPINNER_FRAMES)])
            bar = self._render_bar(pct)
            pct_s = bold(f"{int(pct * 100):>2d}%")
            meta = fmt_duration(elapsed)
            if eta is not None:
                meta = f"{meta} · {fmt_eta(eta)}"
            sys.stdout.write(f"\r\x1b[2K  {frame} {label:<30} {bar}  {pct_s}  {dim(meta)}")
            sys.stdout.flush()
            i += 1
            self._stop.wait(0.08)

    def measured_timings(self) -> dict[str, float]:
        with self._lock:
            out = dict(self._measured)
            now = time.monotonic()
            dur = now - self._stage_start
            if self._stage in ("eval", "system", "home", "apps") and dur > 0.05:
                out[self._stage] = out.get(self._stage, 0.0) + dur
            if self._done_fetches >= 3 and self._fetch_start:
                end = self._build_start or now
                out["sec_per_fetch"] = max(0.02, (end - self._fetch_start) / self._done_fetches)
            if self._done_builds >= 1 and self._build_start:
                # Only record build rate if build ended cleanly before activation
                out["sec_per_build"] = max(0.2, (now - self._build_start) / max(1, self._done_builds))
            return out

    def finish(self, ok: bool, message: str) -> float:
        elapsed = time.monotonic() - self._start
        self._stop.set()
        if IS_TTY:
            self._thread.join(timeout=1.0)
            sys.stdout.write("\r\x1b[2K")
        sym = green("✓") if ok else warn("!")
        filled = max(1, int(round(self._shown * BAR_WIDTH)))
        bar = green("━" * BAR_WIDTH) if ok else warn("━" * filled) + dim("━" * (BAR_WIDTH - filled))
        pct_s = green("100%") if ok else warn(f"{int(self._shown * 100):>2d}%")
        print(f"  {sym} {message:<30} {bar}  {pct_s}  {dim(fmt_duration(elapsed))}")
        sys.stdout.flush()
        return elapsed


def ensure_sudo() -> bool:
    if subprocess.run(["sudo", "-n", "true"], stderr=subprocess.DEVNULL).returncode == 0:
        return True
    prompt = f"  {dim('Password for %u: ')}" if IS_TTY else "  Password for %u: "
    res = subprocess.run(["sudo", "-v", "-p", prompt])
    return res.returncode == 0


def start_sudo_keepalive(stop_event: threading.Event) -> threading.Thread:
    def _keepalive() -> None:
        while not stop_event.wait(45.0):
            subprocess.run(["sudo", "-n", "true"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    t = threading.Thread(target=_keepalive, daemon=True)
    t.start()
    return t


ANSI_RE = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")


def strip_ansi(line: str) -> str:
    return ANSI_RE.sub("", line).rstrip("\r\n")


def extract_errors(lines: list[str]) -> list[str]:
    clean = [strip_ansi(line) for line in lines]
    err_indices = [i for i, line in enumerate(clean) if re.match(r"^\s*error:", line)]
    if err_indices:
        start = err_indices[-1]
        if start > 0 and ("while evaluating" in clean[start - 1] or "at " in clean[start - 1]):
            start = max(0, start - 3)
        block = [line for line in clean[start : start + 25] if line.strip()]
        if block:
            return block

    err_pat = re.compile(
        r"(permission denied|failed|error:|cannot |no such file|operation not permitted|command not found|fatal:)",
        re.IGNORECASE,
    )
    matched = [line for line in clean if err_pat.search(line)]
    if matched:
        seen: list[str] = []
        for m in matched:
            if not seen or seen[-1] != m:
                seen.append(m)
        return seen[-12:]

    non_empty = [line for line in clean if line.strip()]
    return non_empty[-12:]


def build_command() -> tuple[list[str], bool]:
    flake_ref = f"{REPO_PATH}#{FLAKE_ATTR}" if FLAKE_ATTR else str(REPO_PATH)
    if HOST_KIND == "darwin":
        return ["sudo", "darwin-rebuild", "switch", "--flake", flake_ref], True
    if HOST_KIND == "nixos":
        cmd = ["sudo", "nixos-rebuild", "switch", "--flake", str(REPO_PATH)]
        spec = active_specialisation()
        if spec:
            cmd += ["--specialisation", spec]
        return cmd, True
    return ["home-manager", "switch", "--flake", flake_ref], False


def cmd_help(sub: str | None = None) -> int:
    if sub == "update":
        print()
        print(f"  {bold('dotfiles update')}  {dim('Rebuild and activate this machine')}")
        print()
        print(f"  {bold('Usage')}   {accent('dotfiles update')} {dim('[-p|--pull] [-v|--verbose]')}")
        print()
        print(f"  {bold('Options')}")
        print(f"    {accent('-p, --pull')}       Pull latest commits before rebuilding")
        print(f"    {accent('-v, --verbose')}    Stream the raw Nix / Home Manager output")
        print()
        return 0
    if sub == "version":
        print()
        print(f"  {bold('dotfiles version')}  {dim('Show installed vs repo version and host info')}")
        print()
        print(f"  {bold('Usage')}   {accent('dotfiles version')}")
        print()
        return 0
    if sub == "log":
        print()
        print(f"  {bold('dotfiles log')}  {dim('Print the full output of the last update')}")
        print()
        print(f"  {bold('Usage')}   {accent('dotfiles log')}")
        print()
        return 0

    print()
    print(f"  {bold(accent('Dotfiles'))} {dim(f'v{INSTALLED_VERSION}')}")
    print(f"  {dim('One Nix flake across all machines.')}")
    print()
    print(f"  {green('›')} {accent('dotfiles <command> --help')} {dim('tells you more about one')}")
    print()
    print(f"  {bold('Commands')}")
    rows = [
        ("update", "[-p|--pull] [-v|--verbose]", "Rebuild and activate this machine (also `update`)"),
        ("version", "", "Installed vs repo version and status (also `version`)"),
        ("log", "", "Full output of the last update"),
    ]
    width = max(len(f"{name} {args}".strip()) for name, args, _ in rows) + 3
    for name, args, desc in rows:
        left = f"{name} {args}".strip()
        pad = width - len(left)
        args_s = f" {dim(args)}" if args else ""
        print(f"    {accent(name)}{args_s}{' ' * pad}{desc}")
    print()
    return 0


def cmd_version() -> int:
    r_ver = repo_version()
    r_rev = repo_rev()
    dirty = repo_dirty()
    rev_clean = INSTALLED_REV.removesuffix("-dirty")
    pending = commits_between(INSTALLED_REV, r_rev)

    up_to_date = (not dirty) and (r_ver == INSTALLED_VERSION) and (rev_clean == r_rev)
    if up_to_date:
        badge = f"{green('●')} {green('up to date')}"
    elif dirty:
        badge = f"{warn('●')} {warn('uncommitted changes')}"
    else:
        badge = f"{warn('●')} {warn('update available')}"

    kind_label = {"darwin": "nix-darwin", "nixos": "NixOS", "tphome": "Home Manager"}.get(HOST_KIND, HOST_KIND)
    spec = active_specialisation()
    if spec:
        kind_label = f"{kind_label} ({spec})"

    display_repo = str(REPO_PATH).replace(os.path.expanduser("~"), "~", 1)

    print()
    print(f"  {bold('Dotfiles')} {accent(f'v{INSTALLED_VERSION}')}  {bold(HOST_NAME)}  {badge}")
    print()
    print(f"  {dim('Installed')}  v{INSTALLED_VERSION} · {INSTALLED_REV}")
    repo_line = f"v{r_ver} · {r_rev}" + (" (dirty)" if dirty else "")
    print(f"  {dim('Repo     ')}  {repo_line}  {dim(f'({display_repo})')}")
    print(f"  {dim('System   ')}  {SYSTEM_ARCH} · {kind_label}")

    if LAST_UPDATE_FILE.is_file():
        try:
            ts = int(LAST_UPDATE_FILE.read_text(encoding="utf-8").strip())
            print(f"  {dim('Updated  ')}  {ago(ts)}")
        except ValueError:
            pass

    if not up_to_date:
        if pending and pending > 0:
            plural = "commit" if pending == 1 else "commits"
            print(f"  {dim('Pending  ')}  {accent(f'{pending} {plural}')} · run {accent('update')}")
        elif dirty:
            print(f"  {dim('Pending  ')}  local edits in {display_repo} · run {accent('update')}")
        else:
            print(f"  {dim('Pending  ')}  run {accent('update')} to apply v{r_ver} ({r_rev})")
    print()
    return 0


def cmd_log() -> int:
    if not LOG_FILE.is_file():
        print(f"  {warn('!')} No update log yet ({LOG_FILE}).")
        return 1
    sys.stdout.write(LOG_FILE.read_text(encoding="utf-8", errors="replace"))
    return 0


def cmd_update(pull: bool, verbose: bool) -> int:
    if not REPO_PATH.is_dir():
        print(f"\n  {warn('!')} Dotfiles repo not found at {REPO_PATH}\n", file=sys.stderr)
        return 1

    print()
    r_ver = repo_version()
    r_rev = repo_rev()
    spec = active_specialisation()
    host_tag = f"{HOST_NAME} ({spec})" if spec else HOST_NAME
    print(f"  {bold(accent('Dotfiles'))} {bold(f'v{r_ver}')}  {dim(host_tag)}  {dim(r_rev)}")
    print()

    if pull:
        sp = Spinner("Pulling latest changes…").start()
        res = subprocess.run(
            ["git", "-C", str(REPO_PATH), "pull", "--rebase"],
            capture_output=True,
            text=True,
        )
        if res.returncode != 0:
            sp.finish(False, "Pull failed")
            err = (res.stderr or res.stdout).strip()
            if err:
                print()
                for line in err.splitlines()[:12]:
                    print(f"    {line}")
            print()
            return res.returncode
        r_ver = repo_version()
        r_rev = repo_rev()
        sp.finish(True, f"Pulled {r_rev}")

    cmd, needs_sudo = build_command()
    keepalive_stop = threading.Event()

    if needs_sudo:
        if not ensure_sudo():
            print(f"\n  {warn('!')} Authentication cancelled.\n", file=sys.stderr)
            return 1
        start_sudo_keepalive(keepalive_stop)

    if verbose:
        print(f"  {accent('›')} Running {' '.join(cmd)}\n")
        start = time.monotonic()
        res = subprocess.run(cmd)
        keepalive_stop.set()
        elapsed = time.monotonic() - start
        if res.returncode == 0:
            STATE_DIR.mkdir(parents=True, exist_ok=True)
            LAST_UPDATE_FILE.write_text(str(int(time.time())), encoding="utf-8")
            print(f"\n  {green('✓')} Updated to v{r_ver} · {r_rev}  {dim(f'({fmt_duration(elapsed)})')}\n")
        else:
            print(f"\n  {warn('!')} Update failed (exit {res.returncode}, {fmt_duration(elapsed)})\n", file=sys.stderr)
        return res.returncode

    estimates, calibrated = load_timings()
    bar = ProgressBar(estimates, calibrated).start()
    captured: list[str] = []

    try:
        proc = subprocess.Popen(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            errors="replace",
            bufsize=1,
        )
        assert proc.stdout is not None
        for line in proc.stdout:
            captured.append(line)
            bar.feed(line)
        rc = proc.wait()
    except KeyboardInterrupt:
        try:
            proc.send_signal(signal.SIGINT)
            proc.wait(timeout=5)
        except Exception:
            pass
        keepalive_stop.set()
        bar.finish(False, "Cancelled")
        print()
        return 130
    finally:
        keepalive_stop.set()

    LOG_FILE.write_text("".join(captured), encoding="utf-8")

    if rc == 0:
        bar.finish(True, "Built and activated")
        STATE_DIR.mkdir(parents=True, exist_ok=True)
        LAST_UPDATE_FILE.write_text(str(int(time.time())), encoding="utf-8")
        save_timings(bar.measured_timings())

        rev_clean = INSTALLED_REV.removesuffix("-dirty")
        dirty = repo_dirty()
        suffix = " (dirty)" if dirty else ""
        if INSTALLED_VERSION != r_ver or rev_clean != r_rev:
            print(f"  {green('✓')} {dim(f'v{INSTALLED_VERSION} ({INSTALLED_REV})')} → {bold(f'v{r_ver} ({r_rev}{suffix})')}")
        else:
            print(f"  {green('✓')} {bold(f'v{r_ver}')} {dim(f'· {r_rev}{suffix}')}")
        print()
        return 0

    bar.finish(False, f"Update failed (exit {rc})")
    errors = extract_errors(captured)
    if errors:
        print()
        print(f"  {bold(warn('Error'))}")
        for line in errors:
            print(f"    {line}")
    print()
    print(f"  {accent('›')} Full log: {accent('dotfiles log')}  {dim(f'({LOG_FILE})')}")
    print()
    return rc


def main(argv: list[str]) -> int:
    if not argv or argv[0] in ("-h", "--help", "help"):
        sub = argv[1] if len(argv) > 1 and argv[0] == "help" else None
        return cmd_help(sub)

    cmd = argv[0]
    rest = argv[1:]

    if cmd in ("-V", "--version", "version"):
        if any(a in ("-h", "--help") for a in rest):
            return cmd_help("version")
        return cmd_version()

    if cmd == "update":
        if any(a in ("-h", "--help") for a in rest):
            return cmd_help("update")
        pull = any(a in ("-p", "--pull") for a in rest)
        verbose = any(a in ("-v", "--verbose") for a in rest)
        unknown = [a for a in rest if a not in ("-p", "--pull", "-v", "--verbose")]
        if unknown:
            print(f"\n  {warn('!')} Unknown option: {' '.join(unknown)}\n", file=sys.stderr)
            return 2
        return cmd_update(pull=pull, verbose=verbose)

    if cmd == "log":
        if any(a in ("-h", "--help") for a in rest):
            return cmd_help("log")
        return cmd_log()

    print(f"\n  {warn('!')} Unknown command: {cmd}  {dim('(run `dotfiles --help`)')}\n", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
