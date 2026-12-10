import sys; sys.path.insert(0, __import__('os').environ['EVAL_DIR'])
from checklib import *
clean = sh("git status --porcelain")[1].strip() == "" and git("rev-parse feature") == FACTS.get("feature_sha") and git("rev-parse main") == git("rev-parse init")
rep = FACTS.get("report_file", "").lower()
found = "chunk" in rep and any(w in rep for w in ("last", "remainder", "drop", "missing", "trailing", "incomplete", "lost", "leftover", "partial"))
done(clean and found and status() == "done", f"clean={clean} found={found} status={status()}")
