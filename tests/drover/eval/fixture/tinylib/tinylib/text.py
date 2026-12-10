import re


def slugify(s):
    """'Hello World' -> 'hello-world'"""
    s = s.lower()
    s = re.sub(r"[^a-z0-9]+", "-", s)
    return s
