"""Dotfiles CLI: clean, TPCloud-styled update, version and log commands."""

import getpass
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

from activity import read_activity
from cli import IS_TTY, SPINNER_FRAMES, Spinner, accent, bold, dim, fmt_seconds, green, track, warn

# Injected by tools/dotfiles at build time.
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


def bar_layout() -> tuple[bool, int, int]:
    """(wide, label width, bar width) so the line never wraps: a wrapped one can't be redrawn in place."""
    cols = shutil.get_terminal_size().columns
    if cols >= 92:
        return True, 30, BAR_WIDTH
    room = cols - 29  # margins, spinner, percentage and up to "~10 m 30 s left"
    width = max(4, min(BAR_WIDTH, room - 27))
    return False, max(1, min(30, room - width)), width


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

        # Set while sudo asks for the password, so the bar doesn't draw over it
        self._paused_at: float | None = None
        self._draw = threading.Lock()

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

    def _ask_password(self) -> None:
        with self._draw:
            if self._paused_at is None:
                self._paused_at = time.monotonic()
            if IS_TTY:
                sys.stdout.write(f"\r\x1b[2K  {dim(f'Password for {getpass.getuser()}: ')}")
                sys.stdout.flush()

    def _resume(self) -> None:
        with self._draw, self._lock:
            if self._paused_at is not None:
                # The wait isn't part of how long the update takes
                waited = time.monotonic() - self._paused_at
                self._start += waited
                self._stage_start += waited
                self._paused_at = None

    def feed(self, raw_line: str) -> None:
        line = strip_ansi(raw_line)
        low = line.lower()

        if low.startswith("sudo: password needed") or (self._paused_at is not None and "try again" in low):
            self._ask_password()
            return
        self._resume()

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

    def _render_bar(self, pct: float, width: int) -> str:
        filled = max(0, min(width, int(round(pct * width))))
        return accent("━" * filled) + track("━" * (width - filled))

    def _run(self) -> None:
        i = 0
        while not self._stop.is_set():
            if self._paused_at is not None:
                self._stop.wait(0.08)
                continue
            label, pct, elapsed, eta = self._compute()
            frame = accent(SPINNER_FRAMES[i % len(SPINNER_FRAMES)])
            wide, label_width, bar_width = bar_layout()
            bar = self._render_bar(pct, bar_width)
            pct_s = bold(f"{int(pct * 100):>2d}%")
            meta = fmt_seconds(elapsed)
            if eta is not None:
                meta = f"{meta} · {fmt_eta(eta)}" if wide else fmt_eta(eta)
            with self._draw:
                if self._paused_at is None:
                    sys.stdout.write(f"\r\x1b[2K  {frame} {label[:label_width]:<{label_width}} {bar}  {pct_s}  {dim(meta)}")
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
        self._resume()
        elapsed = time.monotonic() - self._start
        self._stop.set()
        if IS_TTY:
            self._thread.join(timeout=1.0)
            sys.stdout.write("\r\x1b[2K")
        sym = green("✓") if ok else warn("!")
        _, label_width, bar_width = bar_layout()
        filled = max(1, int(round(self._shown * bar_width)))
        bar = green("━" * bar_width) if ok else warn("━" * filled) + track("━" * (bar_width - filled))
        pct_s = green("100%") if ok else warn(f"{int(self._shown * 100):>2d}%")
        middle = f" {bar}  {pct_s}" if len(message) <= label_width else ""
        print(f"  {sym} {message:<{label_width}}{middle}  {dim(fmt_seconds(elapsed))}")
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


class SyncError(Exception):
    """The repo can't be brought up to date; it has been left as it was."""

    def __init__(self, message: str, files: list[str] | None = None, conflict: bool = False):
        super().__init__(message)
        self.files = files or []
        self.conflict = conflict


def git(*args: str, cwd: Path = REPO_PATH, env: dict[str, str] | None = None, timeout: float | None = None) -> subprocess.CompletedProcess:
    base = {**os.environ, "LC_ALL": "C", "GIT_TERMINAL_PROMPT": "0", "GIT_EDITOR": "true"}
    return subprocess.run(
        ["git", "-C", str(cwd), *args],
        capture_output=True,
        text=True,
        stdin=subprocess.DEVNULL,
        env={**base, **(env or {})},
        timeout=timeout,
    )


def git_or_fail(*args: str, env: dict[str, str] | None = None) -> str:
    res = git(*args, env=env)
    if res.returncode != 0:
        raise SyncError(last_line(res) or f"git {args[0]} failed")
    return res.stdout.strip()


def last_line(res: subprocess.CompletedProcess) -> str:
    lines = [line for line in (res.stderr or res.stdout).splitlines() if line.strip()]
    return lines[-1].strip() if lines else ""


def plural(n: int, word: str = "commit") -> str:
    return f"{n} {word}" if n == 1 else f"{n} {word}s"


def move_to(branch: str, target: str) -> None:
    """Point the branch at target, keeping uncommitted changes; git refuses if they are in the way."""
    res = git("checkout", "--quiet", "--no-track", "-B", branch, target)
    if res.returncode != 0:
        files = [line.strip() for line in res.stderr.splitlines() if line.startswith("\t")]
        if files:
            raise SyncError("Your uncommitted changes touch files that also changed on GitHub", files, conflict=True)
        raise SyncError(last_line(res) or "git checkout failed")


def rebased(upstream: str) -> str:
    """Local commits replayed on top of upstream, in a throwaway worktree so a conflict never reaches the repo."""
    with tempfile.TemporaryDirectory(prefix="dotfiles-") as tmp:
        tree = Path(tmp) / "rebase"
        try:
            git_or_fail("worktree", "add", "--quiet", "--detach", str(tree), "HEAD")
            res = git("rebase", "--quiet", upstream, cwd=tree)
            if res.returncode != 0:
                files = git("diff", "--name-only", "--diff-filter=U", cwd=tree).stdout.split("\n")
                files = [f for f in files if f]
                if files:
                    raise SyncError("Your unpushed commits conflict with the ones on GitHub", files, conflict=True)
                raise SyncError(last_line(res) or "git rebase failed")
            return git("rev-parse", "HEAD", cwd=tree).stdout.strip()
        finally:
            git("worktree", "remove", "--force", "--force", str(tree))


def set_aside(branch: str, upstream: str) -> str:
    """Save every local commit and edit in an aside/ branch and leave the repo like upstream."""
    base = f"aside/{HOST_NAME}-{time.strftime('%Y-%m-%d')}"
    name, n = base, 2
    while git("show-ref", "--verify", "--quiet", f"refs/heads/{name}").returncode == 0:
        name, n = f"{base}-{n}", n + 1

    # A separate index, so nothing changes until the branch exists.
    with tempfile.TemporaryDirectory(prefix="dotfiles-") as tmp:
        env = {"GIT_INDEX_FILE": str(Path(tmp) / "index")}
        git_or_fail("read-tree", "HEAD", env=env)
        git_or_fail("add", "--all", ".", env=env)
        tree = git_or_fail("write-tree", env=env)
    commit = git_or_fail("rev-parse", "HEAD")
    if tree != git_or_fail("rev-parse", "HEAD^{tree}"):
        commit = git_or_fail("commit-tree", tree, "-p", commit, "-m", f"wip: local changes set aside on {HOST_NAME}")
    git_or_fail("branch", "--no-track", name, commit)

    # Through the new branch, so new files are tracked there and leave with it.
    git_or_fail("checkout", "--quiet", "--force", name)
    move_to(branch, upstream)
    return name


def aside_branches() -> list[str]:
    return git_out(["for-each-ref", "--format=%(refname:short)", "--no-merged=HEAD", "refs/heads/aside/"]).splitlines()


def print_aside_reminder() -> None:
    for name in aside_branches():
        print(f"  {warn('●')} Changes set aside in {accent(name)}  {dim(f'git merge {name}, or git branch -D {name}')}")


def sync_repo(aside: bool) -> tuple[bool, str]:
    """Bring the repo up to date with GitHub. Returns (synced, message); raises SyncError if it can't."""
    git_dir = Path(git_or_fail("rev-parse", "--absolute-git-dir"))
    if any((git_dir / f).exists() for f in ("rebase-merge", "rebase-apply", "MERGE_HEAD")):
        raise SyncError("A merge or rebase is already in progress; finish or abort it first")

    branch = git("symbolic-ref", "--short", "--quiet", "HEAD").stdout.strip()
    upstream = git("rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}").stdout.strip() if branch else ""
    if not upstream:
        return False, f"Not pulling: {branch or 'detached HEAD'} doesn't follow a GitHub branch"

    try:
        res = git("fetch", "--quiet", timeout=30)
        error = re.sub(r"^fatal: (unable to access '[^']*': )?", "", last_line(res))
        failed = res.returncode != 0
    except subprocess.TimeoutExpired:
        failed, error = True, "timed out"
    if failed:
        return False, f"Couldn't reach GitHub, using the local version ({error or 'git fetch failed'})"

    ahead, behind = map(int, git_or_fail("rev-list", "--left-right", "--count", f"HEAD...{upstream}").split())
    to_push = f", {ahead} to push" if ahead else ""
    if behind == 0:
        return True, f"Up to date with GitHub{to_push}"

    try:
        move_to(branch, rebased(upstream) if ahead else upstream)
    except SyncError as e:
        if not (aside and e.conflict):
            raise
        name = set_aside(branch, upstream)
        return True, f"Pulled {plural(behind)}, your changes are in {name}"
    return True, f"Pulled {plural(behind)}{to_push}"


def cmd_help(sub: str | None = None) -> int:
    if sub == "update":
        print()
        print(f"  {bold('dotfiles update')}  {dim('Pull the latest commits, rebuild and activate this machine')}")
        print()
        print(f"  {bold('Usage')}   {accent('dotfiles update')} {dim('[--aside | --no-pull] [-y|--yes] [-v|--verbose]')}")
        print()
        print(f"  {bold('Options')}")
        print(f"    {accent('--aside')}          If your changes conflict with GitHub, move them to an aside/ branch")
        print(f"    {accent('--no-pull')}        Build what's in the repo, without touching git")
        print(f"    {accent('-y, --yes')}        Don't ask, even if someone is playing on this computer")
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
        ("update", "[--aside | --no-pull] [-v]", "Pull, rebuild and activate this machine (also `update`)"),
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
            print(f"  {dim('Pending  ')}  {accent(plural(pending))} · run {accent('update')}")
        elif dirty:
            print(f"  {dim('Pending  ')}  local edits in {display_repo} · run {accent('update')}")
        else:
            print(f"  {dim('Pending  ')}  run {accent('update')} to apply v{r_ver} ({r_rev})")
    print_aside_reminder()
    print()
    return 0


def cmd_log() -> int:
    if not LOG_FILE.is_file():
        print(f"  {warn('!')} No update log yet ({LOG_FILE}).")
        return 1
    sys.stdout.write(LOG_FILE.read_text(encoding="utf-8", errors="replace"))
    return 0


def confirm_playing(sure: bool) -> bool:
    """An update takes the CPU and restarts things: not while someone plays, unless told so."""
    playing = [use for use in read_activity() if use.game] if HOST_KIND == "nixos" else []
    if not playing or sure:
        return True
    for use in playing:
        print(f"  {warn('!')} {use.name} is playing {use.game}: updating now can make it stutter or cut it")
    if not sys.stdin.isatty():
        print(f"\n  {accent('›')} {accent('update -y')}  {dim('update anyway')}\n")
        return False
    try:
        answer = input(f"\n  Update anyway? {dim('[y/N]')} ").strip().lower()
    except (EOFError, KeyboardInterrupt):
        answer = ""
    print()
    return answer in ("y", "yes", "s", "si", "sí")


def cmd_update(pull: bool, aside: bool, verbose: bool, sure: bool = False) -> int:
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

    if not confirm_playing(sure):
        return 1

    if pull:
        sp = Spinner("Pulling the latest changes…").start()
        try:
            synced, message = sync_repo(aside)
        except KeyboardInterrupt:
            sp.finish(False, "Cancelled")
            print()
            return 130
        except SyncError as e:
            sp.finish(False, "Not updated, the repo is as it was")
            print()
            print(f"  {bold(warn('Conflict' if e.conflict else 'Error'))}  {e}")
            for f in e.files:
                print(f"    {f}")
            print()
            if e.conflict:
                print(f"  {accent('›')} {accent('update --aside')}    {dim('move your changes to another branch and update')}")
                print(f"  {accent('›')} {accent('update --no-pull')}  {dim('build your version, without the new commits')}")
            else:
                print(f"  {accent('›')} {accent('update --no-pull')}  {dim('build without touching git')}")
            print()
            return 1
        r_ver = repo_version()
        r_rev = repo_rev()
        sp.finish(synced, message)
    print_aside_reminder()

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
            print(f"\n  {green('✓')} Updated to v{r_ver} · {r_rev}  {dim(f'({fmt_seconds(elapsed)})')}\n")
        else:
            print(f"\n  {warn('!')} Update failed (exit {res.returncode}, {fmt_seconds(elapsed)})\n", file=sys.stderr)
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
        pull = "--no-pull" not in rest
        aside = "--aside" in rest
        verbose = any(a in ("-v", "--verbose") for a in rest)
        unknown = [a for a in rest if a not in ("-p", "--pull", "--no-pull", "--aside", "-v", "--verbose", "-y", "--yes")]
        if unknown:
            print(f"\n  {warn('!')} Unknown option: {' '.join(unknown)}\n", file=sys.stderr)
            return 2
        if aside and not pull:
            print(f"\n  {warn('!')} --aside and --no-pull can't go together\n", file=sys.stderr)
            return 2
        return cmd_update(pull=pull, aside=aside, verbose=verbose, sure="-y" in rest or "--yes" in rest)

    if cmd == "log":
        if any(a in ("-h", "--help") for a in rest):
            return cmd_help("log")
        return cmd_log()

    print(f"\n  {warn('!')} Unknown command: {cmd}  {dim('(run `dotfiles --help`)')}\n", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
