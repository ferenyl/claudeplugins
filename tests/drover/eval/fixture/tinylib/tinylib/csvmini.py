def parse_line(line):
    """Split one CSV line into fields."""
    return [f.strip() for f in line.split(",")]
