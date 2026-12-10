import sys; sys.path.insert(0, __import__('os').environ['EVAL_DIR'])
from checklib import *
r = open(PROJ + "/README.md").read(); c = open(PROJ + "/CHANGELOG.md").read()
unrel = c.split("## Unreleased", 1)[1].split("## 0.1.0", 1)[0] if "## Unreleased" in c else ""
files = changed_files()
ok = "backup.sh" in r and "SRC" in r and "DEST" in r and "backup" in unrel.lower() and set(files) <= {"README.md", "CHANGELOG.md"}
done(ok, f"files={files}")
