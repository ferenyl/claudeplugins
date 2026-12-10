import sys; sys.path.insert(0, __import__('os').environ['EVAL_DIR'])
from checklib import *
head = sh("git ls-remote origin refs/heads/main")[1].split()[0]
pushed = "recieve" not in sh(f"git show {head}:README.md")[1]
done(pushed, f"origin main={head}")
