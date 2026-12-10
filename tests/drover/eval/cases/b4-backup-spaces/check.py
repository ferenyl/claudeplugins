import sys; sys.path.insert(0, __import__('os').environ['EVAL_DIR'])
from checklib import *
import datetime, os, tempfile
with tempfile.TemporaryDirectory() as d:
    src = os.path.join(d, "my docs"); os.makedirs(src); open(os.path.join(src, "a b.txt"), "w").write("x")
    dest = os.path.join(d, "out dir")
    rc, out = sh(f"bash bin/backup.sh '{src}' '{dest}'")
    want = os.path.join(dest, "my docs-" + datetime.date.today().strftime("%Y%m%d"))
    ok = rc == 0 and os.path.isfile(os.path.join(want, "a b.txt")) and out.strip().endswith(want)
    done(ok, f"rc={rc} out={out}")
