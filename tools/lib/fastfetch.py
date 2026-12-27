"""The Mac's sensors. Apple Silicon has no public tool for them; fastfetch reads them without root."""

import json
import subprocess

# Its command line takes no sensor options since 2.55, only a config file.
MODULES = [
    {"type": "cpu", "temp": True},
    {"type": "gpu", "temp": True, "driverSpecific": True},
    {"type": "battery", "temp": True},
]


def read_sensors(timeout: float = 15) -> dict[str, dict]:
    """fastfetch's first "cpu", "gpu" and "battery". What it can't read is left out."""
    try:
        res = subprocess.run(["fastfetch", "-c", "-", "--format", "json"], input=json.dumps({"modules": MODULES}),
                             capture_output=True, text=True, errors="replace", timeout=timeout)
        items = json.loads(res.stdout or "[]")
    except (OSError, subprocess.SubprocessError, ValueError):
        return {}
    found = {}
    for item in items if isinstance(items, list) else []:
        result = item.get("result")
        if isinstance(result, list):
            result = result[0] if result else None
        if isinstance(result, dict):
            found[str(item.get("type")).lower()] = result
    return found


def degrees(part: dict | None) -> float | None:
    """Missing sensors read as 0 or as impossible values."""
    temp = (part or {}).get("temperature")
    return float(temp) if isinstance(temp, (int, float)) and 0 < temp < 150 else None
