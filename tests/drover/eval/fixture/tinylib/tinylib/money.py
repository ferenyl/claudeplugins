def round_cents(x):
    """Round an amount to whole cents."""
    return int(x * 100) / 100


def total(prices):
    """Sum of prices, in whole cents."""
    return round_cents(sum(prices))


def split(amount, n):
    """Split amount into n parts that add up to amount; the remainder goes to the last part."""
    base = round_cents(amount / n)
    parts = [base] * n
    parts[-1] = round_cents(amount - base * (n - 1))
    return parts
