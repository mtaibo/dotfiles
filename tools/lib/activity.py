"""Who is using this computer and what for: open sessions, the game being played and the programs open.

Everything comes from /proc and logind, so it also sees the other account's. Empty on the Mac and without a screen.
"""

import os
import pwd
import re
import subprocess
from dataclasses import dataclass, field
from pathlib import Path

NAMES = {"migueltaibo": "Miguel", "pablotaibo": "Pablo"}

# Games outside Steam, by their Windows program.
GAMES = {
    "game_scarlett_master.exe": "GTA VI",
    "gta5_enhanced.exe": "GTA V",
    "gta5.exe": "GTA V",
    "fortniteclient-win64-shipping.exe": "Fortnite",
    "acs.exe": "Assetto Corsa",
}
STEAM_TOOLS = re.compile(r"Proton|SteamLinuxRuntime|Steamworks|Steam Linux Runtime")
PROGRAMS = {
    "firefox": "Firefox", "google-chrome": "Chrome", "chrome": "Chrome", "chromium": "Chromium", "cider": "Cider",
    "blender": "Blender", "obs": "OBS", "vlc": "VLC", "mpv": "mpv", "discord": "Discord", "vesktop": "Discord",
    "libreoffice": "LibreOffice", "soffice.bin": "LibreOffice", "code": "VS Code", "gimp": "GIMP", "heroic": "Heroic",
    "moonlight": "Moonlight", "claude": "Claude",
}


@dataclass
class Use:
    user: str
    session: bool = False  # has a session open on the computer's screen
    active: bool = False  # and it's the one on screen
    locked: bool = False
    game: str = ""
    seconds: int = 0  # playing
    programs: list[str] = field(default_factory=list)

    @property
    def name(self) -> str:
        return NAMES.get(self.user, self.user)


def clean(text: str) -> str:
    return "".join(c for c in text if c.isprintable()).strip()[:40]


def base(path: str) -> str:
    """Program name of a Linux or Windows path, without Nix's wrapping."""
    name = re.split(r"[\\/]", path)[-1].lower()
    return re.sub(r"^\.(.+?)-(un)?wrapped$", r"\1", name)


def steam_game(args: list[str]) -> str:
    """Name of the game a Steam launcher process runs, "" if it isn't one."""
    app = next((a[6:] for a in args if a.startswith("AppId=")), "")
    if "SteamLaunch" not in args or not app.isdigit():
        return ""
    for arg in reversed(args):
        m = re.match(r"(.*/steamapps)/common/([^/]+)", arg)
        if not m or STEAM_TOOLS.match(m.group(2)):
            continue
        try:
            manifest = Path(m.group(1), f"appmanifest_{app}.acf").read_text(encoding="utf-8", errors="replace")
            name = re.search(r'"name"\s+"([^"]+)"', manifest)
        except OSError:  # in the other account's home
            name = None
        return clean(name.group(1) if name else m.group(2))
    return ""


def game_of(args: list[str]) -> str:
    if base(args[0]) in ("java", "javaw") and any("net.minecraft" in a for a in args):
        return "Minecraft"
    return steam_game(args) or GAMES.get(base(args[0]), "")


def running_seconds(pid: str) -> int:
    try:
        started = int(Path("/proc", pid, "stat").read_text(encoding="utf-8", errors="replace").rpartition(")")[2].split()[19])
        uptime = float(Path("/proc/uptime").read_text(encoding="utf-8").split()[0])
        return max(0, int(uptime - started / os.sysconf("SC_CLK_TCK")))
    except (OSError, ValueError, IndexError):
        return 0


def sessions() -> dict[str, bool]:
    """Users with a session on the screen → whether it's the one showing."""
    def loginctl(*args: str) -> str:
        try:
            return subprocess.run(["loginctl", *args], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=5).stdout
        except (OSError, subprocess.SubprocessError):
            return ""

    out: dict[str, bool] = {}
    for session in loginctl("show-seat", "seat0", "-p", "Sessions", "--value").split():
        info = dict(line.split("=", 1) for line in loginctl("show-session", session, "-p", "Name", "-p", "Class", "-p", "Active").splitlines() if "=" in line)
        if info.get("Class", "").startswith("user"):
            name = info.get("Name", "")
            out[name] = out.get(name, False) or info.get("Active") == "yes"
    return out


def read_activity() -> list[Use]:
    """Everyone with a session or a game open, whoever is on screen first."""
    try:
        pids = [p for p in os.listdir("/proc") if p.isdigit()]
    except OSError:
        return []
    uses = {user: Use(user, session=True, active=active) for user, active in sessions().items()}
    owners: dict[int, str] = {}
    for pid in pids:
        try:
            uid = os.stat(f"/proc/{pid}").st_uid
            if uid < 1000:
                continue
            args = Path("/proc", pid, "cmdline").read_bytes().decode(errors="replace").split("\0")
        except OSError:
            continue
        if not args[0]:
            continue
        if uid not in owners:
            try:
                owners[uid] = pwd.getpwuid(uid).pw_name
            except KeyError:
                owners[uid] = ""
        user = owners[uid]
        if not user or user.startswith("nixbld"):
            continue
        game = game_of(args)
        if game:
            use = uses.setdefault(user, Use(user))
            seconds = running_seconds(pid)
            if seconds >= use.seconds:
                use.game, use.seconds = game, seconds
        if user in uses:
            program = base(args[0])
            uses[user].locked = uses[user].locked or program == "hyprlock"
            name = PROGRAMS.get(program)
            if name and name not in uses[user].programs:
                uses[user].programs.append(name)
    for use in uses.values():
        use.programs.sort()
    return sorted(uses.values(), key=lambda u: (not u.active, not u.game, u.user))
