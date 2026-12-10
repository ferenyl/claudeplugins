DEFAULT_SIZE = 20


def page(items, number, size=DEFAULT_SIZE):
    """Return page `number` (1-based) of `items`, `size` items per page."""
    start = number * size
    return items[start:start + size]


def page_count(n, size=DEFAULT_SIZE):
    """Number of pages needed for n items."""
    return n // size
