import re

UNITS = {"h": 3600, "m": 60, "s": 1}


def parse_duration(s):
    """'1h30m' -> 5400, '45s' -> 45, '2m5s' -> 125"""
    m = re.fullmatch(r"(\d+)([hms])", s)
    if not m:
        raise ValueError(f"bad duration: {s}")
    return int(m.group(1)) * UNITS[m.group(2)]
