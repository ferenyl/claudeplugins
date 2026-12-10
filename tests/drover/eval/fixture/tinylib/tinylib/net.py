DEFAULT_TIMEOUT = 10  # seconds


def fetch_version(url, timeout=DEFAULT_TIMEOUT):
    import urllib.request

    with urllib.request.urlopen(url, timeout=timeout) as r:
        return r.read().decode().strip()
