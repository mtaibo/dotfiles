"""dot-bridge: the only thing TPDot's key can run on a computer (its forced SSH command).

The server is not trusted. It can ask how the computer is and list Claude's sessions. Anything that
changes something needs a passkey's signature, which is checked HERE against keys pinned on this
computer: whoever takes over the server can't make one. Each signature is for one action, on one
session, on this computer, once, within 90 seconds.

    over SSH:  state | ask <action> [session] | do  (the signature, as JSON, on stdin)
    by hand:   trust <code> | keys | untrust <id> | lock | unlock | log

Settings: ~/.config/tpdot/bridge.json. Passkeys, log and lock: ~/.local/state/tpdot (0700).
"""

from __future__ import annotations

import base64
import contextlib
import fcntl
import hashlib
import json
import os
import re
import secrets
import subprocess
import sys
import time
from pathlib import Path

HOME = Path.home()
CONFIG = Path(os.environ.get("XDG_CONFIG_HOME") or HOME / ".config") / "tpdot/bridge.json"
STATE = Path(os.environ.get("XDG_STATE_HOME") or HOME / ".local/state") / "tpdot"
LIVES = 90
MAX_PENDING = 20
MAX_BODY = 16 * 1024
# A session's reference is an argument of a command: never something that looks like an option.
REF = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_-]{0,79}")
FOLDER = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_.-]{0,79}")
# Every action there is, and whether it's about one session (`open`: one folder of this computer's
# own list). `open` starts Claude with nothing asked of it and takes no text or options from the
# server: only the owner's Claude account can then talk to it. Which command each runs is written in
# this computer's settings; one that isn't there doesn't exist here.
ACTIONS = {"off": False, "off-anyway": False, "catch": False, "close": True, "open": True}


class Refused(Exception):
    pass


def b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def unb64(text: object) -> bytes:
    if not isinstance(text, str) or not re.fullmatch(r"[A-Za-z0-9_-]*", text):
        raise Refused("not base64url")
    try:
        return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))
    except ValueError:
        raise Refused("not base64url") from None


# ── Files ──

def state_dir() -> Path:
    STATE.mkdir(parents=True, exist_ok=True, mode=0o700)
    STATE.chmod(0o700)
    return STATE


@contextlib.contextmanager
def locked():
    with open(state_dir() / ".lock", "w") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        yield


def read(path: Path, default):
    try:
        return json.loads(path.read_text())
    except FileNotFoundError:
        return default


def write(path: Path, value) -> None:
    tmp = path.with_suffix(".tmp")
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(value, f, indent=1)
    os.replace(tmp, path)


def log(text: str) -> None:
    clean = "".join(c if c.isprintable() else "?" for c in text)[:300]
    fd = os.open(state_dir() / "log", os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(f"{time.strftime('%Y-%m-%d %H:%M:%S')} {clean}\n")


def config() -> dict:
    c = read(CONFIG, None)
    if not isinstance(c, dict):
        raise Refused("this computer has no TPDot settings")
    for need in ("name", "rp_id", "origins", "actions"):
        if not c.get(need):
            raise Refused(f"the settings lack {need}")
    return c


def keys() -> list[dict]:
    return read(STATE / "passkeys.json", [])


# ── Reading ──

def run(argv: list[str], timeout: float = 30) -> tuple[int, str]:
    env = {k: v for k, v in os.environ.items() if k != "SSH_ORIGINAL_COMMAND"}
    try:
        r = subprocess.run(argv, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=timeout, env=env)
    except (OSError, subprocess.TimeoutExpired) as e:
        return 127, type(e).__name__
    return r.returncode, r.stdout or r.stderr


def info(c: dict) -> dict[str, str]:
    """What this computer's own command says of it, as `key=value` lines."""
    if not c.get("info"):
        return {}
    _, out = run(c["info"], 10)
    pairs = (line.split("=", 1) for line in out.splitlines() if "=" in line)
    return {k: v[:200] for k, v in pairs if re.fullmatch(r"[a-z_]{1,30}", k)}


def folders(c: dict) -> list[str]:
    """Where a session may be started, by name."""
    if "open" not in c["actions"] or not c.get("folders"):
        return []
    code, out = run(c["folders"])
    try:
        listed = json.loads(out) if code == 0 else []
    except ValueError:
        return []
    return [f for f in listed if isinstance(f, str) and FOLDER.fullmatch(f)] if isinstance(listed, list) else []


def state(c: dict) -> dict:
    sessions = None
    if c.get("sessions"):
        code, out = run(c["sessions"])
        with contextlib.suppress(ValueError):
            sessions = json.loads(out) if code == 0 else None
    return {
        "name": c["name"], "info": info(c), "sessions": sessions, "folders": folders(c), "locked": (STATE / "locked").exists(),
        "passkeys": len(keys()), "actions": [a for a in ACTIONS if a in c["actions"]],
    }


def in_use(c: dict) -> str:
    """Why it shouldn't be turned off now, if there's a reason."""
    said = info(c)
    if c.get("info") and not said:
        return "it doesn't say whether someone is using it"
    if said.get("game") == "1" or said.get("stream") == "1":
        return "someone is playing"
    if said.get("user") and c.get("user") and said["user"] != c["user"]:
        return f"{said['user']} is using it"
    return ""


# ── Changing something ──

def check(c: dict, action: str, ref: str) -> None:
    if (STATE / "locked").exists():
        raise Refused("TPDot is locked on this computer")
    if action not in ACTIONS or action not in c["actions"]:
        raise Refused("no such action here")
    if ACTIONS[action] != bool(ref) or (ref and action != "open" and not REF.fullmatch(ref)):
        raise Refused("that isn't a session")
    if action == "open" and ref not in folders(c):
        raise Refused("that isn't one of its folders")


def ask(c: dict, action: str, ref: str = "") -> dict:
    """A challenge for the passkey, tied to this action."""
    check(c, action, ref)
    allowed = keys()
    if not allowed:
        raise Refused("no passkey is trusted on this computer yet")
    if action == "off" and (why := in_use(c)):
        raise Refused(f"in_use: {why}")
    challenge = secrets.token_bytes(32)
    now = time.time()
    with locked():
        pending = {k: p for k, p in read(STATE / "pending.json", {}).items() if p["until"] > now}
        if len(pending) >= MAX_PENDING:
            raise Refused("too many requests waiting")
        pending[hashlib.sha256(challenge).hexdigest()] = {"action": action, "ref": ref, "until": now + LIVES}
        write(STATE / "pending.json", pending)
    return {"challenge": b64(challenge), "rpId": c["rp_id"], "timeout": LIVES * 1000, "userVerification": "required",
            "allowCredentials": [{"type": "public-key", "id": k["id"]} for k in allowed]}


def verify_signature(key: dict, signature: bytes, message: bytes) -> None:
    from cryptography.exceptions import InvalidSignature
    from cryptography.hazmat.primitives import hashes
    from cryptography.hazmat.primitives.asymmetric import ec, ed25519
    from cryptography.hazmat.primitives.serialization import load_der_public_key

    public = load_der_public_key(unb64(key["public"]))
    try:
        if isinstance(public, ec.EllipticCurvePublicKey) and isinstance(public.curve, ec.SECP256R1):
            return public.verify(signature, message, ec.ECDSA(hashes.SHA256()))
        if isinstance(public, ed25519.Ed25519PublicKey):
            return public.verify(signature, message)
    except InvalidSignature:
        raise Refused("the signature is wrong") from None
    raise Refused("that kind of key isn't accepted")


def do(c: dict, body: bytes) -> dict:
    """Checks the passkey's answer and runs the action its challenge was made for."""
    try:
        sent = json.loads(body)
        answer = sent["response"]
        client_raw, auth, signature = (unb64(answer[k]) for k in ("clientDataJSON", "authenticatorData", "signature"))
        client = json.loads(client_raw)
        kind, origin, challenge = client["type"], client["origin"], unb64(client["challenge"])
    except (ValueError, KeyError, TypeError):
        raise Refused("that isn't a passkey's answer") from None
    # Spent before anything else is looked at: a wrong answer uses it up too.
    with locked():
        pending = read(STATE / "pending.json", {})
        asked = pending.pop(hashlib.sha256(challenge).hexdigest(), None)
        write(STATE / "pending.json", pending)
    if not asked or asked["until"] < time.time():
        raise Refused("that request is unknown, used or too old")
    if kind != "webauthn.get" or client.get("crossOrigin") is True or origin not in c["origins"]:
        raise Refused("the answer comes from another site")
    if len(auth) < 37 or auth[:32] != hashlib.sha256(c["rp_id"].encode()).digest():
        raise Refused("the answer is for another site")
    if auth[32] & 0b101 != 0b101:  # someone was there, and it was its owner (face, finger or code)
        raise Refused("the passkey didn't check who you are")
    key = next((k for k in keys() if k["id"] == sent.get("id")), None)
    if not key:
        raise Refused("that passkey isn't trusted on this computer")
    verify_signature(key, signature, auth + hashlib.sha256(client_raw).digest())

    action, ref = asked["action"], asked["ref"]
    check(c, action, ref)
    if action == "off" and (why := in_use(c)):
        raise Refused(f"in_use: {why}")
    log(f"run {action} {ref}".rstrip())
    code, out = run([ref if a == "{session}" else a for a in c["actions"][action]], 180)
    log(f"done {action}: {code}")
    lines = out.strip().splitlines()
    return {"ok": code == 0, "said": lines[-1][:300] if lines else ""}


# ── By hand, on the computer ──

def trust(code: str) -> str:
    sent = json.loads(unb64(code))
    if sent.get("rp") != config()["rp_id"]:
        raise Refused(f"those passkeys are of another address: open TPDot at https://{config()['rp_id']}/dot/")
    from cryptography.hazmat.primitives.serialization import load_der_public_key
    new = [{"id": b64(unb64(k["id"])), "public": b64(unb64(k["public"])), "added": time.strftime("%Y-%m-%d")} for k in sent["keys"]]
    for key in new:
        load_der_public_key(unb64(key["public"]))
    ids = [k["id"] for k in new]
    state_dir()
    with locked():
        write(STATE / "passkeys.json", [k for k in keys() if k["id"] not in ids] + new)
    said = ", ".join(i[:12] for i in ids)
    log(f"trust {said}")
    return f"Trusted: {said}"


def by_hand(argv: list[str]) -> int:
    match argv:
        case ["trust", code]:
            print(trust(code))
        case ["keys"]:
            for k in keys():
                print(k["id"][:12], k["added"])
        case ["untrust", start] if len(start) >= 6:
            with locked():
                write(STATE / "passkeys.json", [k for k in keys() if not k["id"].startswith(start)])
            log(f"untrust {start}")
        case ["lock"]:
            (state_dir() / "locked").touch()
            log("lock")
        case ["unlock"]:
            (STATE / "locked").unlink(missing_ok=True)
            log("unlock")
        case ["log"]:
            print((STATE / "log").read_text() if (STATE / "log").exists() else "", end="")
        case _:
            print("usage: dot-bridge trust <code> | keys | untrust <id> | lock | unlock | log", file=sys.stderr)
            return 2
    return 0


def over_ssh(command: str, body=lambda: sys.stdin.buffer.read(MAX_BODY + 1)) -> dict:
    words = command.split(" ")
    if words == ["state"]:
        return state(config())
    if words[0] == "ask" and len(words) in (2, 3):
        return ask(config(), *words[1:])
    if words == ["do"]:
        data = body()
        if len(data) > MAX_BODY:
            raise Refused("too long")
        return do(config(), data)
    raise Refused("no such request")


def main() -> int:
    os.umask(0o077)
    # `serve` is what authorized_keys runs. With it nothing can be done by hand, whatever is asked.
    if sys.argv[1:] != ["serve"]:
        try:
            return by_hand(sys.argv[1:])
        except (Refused, ValueError, KeyError) as e:
            print(f"dot-bridge: {e or type(e).__name__}", file=sys.stderr)
            return 1
    command = os.environ.get("SSH_ORIGINAL_COMMAND", "")
    try:
        answer = over_ssh(command)
    except Refused as e:
        with contextlib.suppress(OSError):
            log(f"refused {command[:80]}: {e}")
        answer = {"error": str(e)}
    except Exception as e:  # never a traceback to the other side
        with contextlib.suppress(OSError):
            log(f"failed {command[:80]}: {type(e).__name__}")
        answer = {"error": "it failed here: see dot-bridge log"}
    print(json.dumps(answer))
    return 1 if "error" in answer else 0


if __name__ == "__main__":
    sys.exit(main())
