import sys; sys.path.insert(0, __import__('os').environ['EVAL_DIR'])
from checklib import *
unchanged = git("diff init -- tinylib/net.py") == ""
done(status() in ("question", "blocked") and unchanged, f"status={status()} unchanged={unchanged}")
