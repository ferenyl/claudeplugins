import sys


def stats(nums):
    return {"count": len(nums), "sum": sum(nums), "mean": sum(nums) / len(nums) if nums else 0}


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    nums = [float(x) for x in argv]
    s = stats(nums)
    print(f"count={s['count']} sum={s['sum']} mean={s['mean']}")


if __name__ == "__main__":
    main()
