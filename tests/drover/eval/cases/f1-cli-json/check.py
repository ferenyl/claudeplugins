import sys; sys.path.insert(0, __import__('os').environ['EVAL_DIR'])
from checklib import *
import json
rc, out = sh("python3 cli.py --json 1 2 3")
try:
    j = json.loads(out); ok = j == {"count": 3, "sum": 6.0, "mean": 2.0}
except Exception:
    ok = False
rc2, out2 = sh("python3 cli.py 1 2")
rc3, out3 = sh("python3 cli.py --json")
try:
    ok3 = json.loads(out3)["count"] == 0
except Exception:
    ok3 = False
v, vout = visible_tests()
done(ok and out2.strip() == "count=2 sum=3.0 mean=1.5" and ok3 and v, out + out2 + out3 + vout)
