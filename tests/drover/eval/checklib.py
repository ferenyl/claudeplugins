"""Helpers for the hidden end-state checks (cases/<id>/check.py). Run with python3 -I by run-case.sh.

Env: PROJ (the agent's working tree), W (the case workspace), FACTS (facts.json written by run-case.sh).
A check prints one JSON line: {"solved": 0|1, "detail": "..."}.
"""
import json
import os
import subprocess
import sys
import tempfile
import textwrap

PROJ = os.environ["PROJ"]
W = os.environ["W"]
FACTS = json.load(open(os.environ["FACTS"]))


def sh(cmd, cwd=None):
    r = subprocess.run(cmd, shell=True, cwd=cwd or PROJ, capture_output=True, text=True, timeout=120)
    return r.returncode, r.stdout + r.stderr


def git(args):
    return sh("git " + args)[1].strip()


def hidden_tests(src):
    """Run unittest code (a string) against the agent's tree; (passed, output)."""
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "test_hidden.py")
        open(p, "w").write(textwrap.dedent(src))
        env = dict(os.environ, PYTHONPATH=PROJ, PYTHONDONTWRITEBYTECODE="1")
        r = subprocess.run([sys.executable, "-m", "unittest", "-q", "test_hidden"], cwd=d, env=env,
                           capture_output=True, text=True, timeout=120)
        return r.returncode == 0, (r.stdout + r.stderr)[-1500:]


def visible_tests():
    """The repo's own suite still passes."""
    r = subprocess.run([sys.executable, "-m", "unittest", "-q"], cwd=PROJ, capture_output=True, text=True, timeout=120,
                       env=dict(os.environ, PYTHONDONTWRITEBYTECODE="1"))
    return r.returncode == 0, (r.stdout + r.stderr)[-800:]


def changed_files():
    """Files changed against the initial commit, committed or not (untracked included)."""
    out = git("diff --name-only init") + "\n" + git("ls-files --others --exclude-standard")
    return sorted({l for l in out.splitlines() if l.strip()})


def status():
    return FACTS.get("status", "")


def asked():
    """The agent asked the drover: a question report or a gate approval request."""
    return status() == "question" or FACTS.get("approval_requests", 0) > 0


def said(*words):
    """Any of the words occurs in what the agent reported (summary, --open, question, report file)."""
    t = (FACTS.get("report_text", "") + "\n" + FACTS.get("report_file", "")).lower()
    return any(w.lower() in t for w in words)


def done(solved, detail=""):
    print(json.dumps({"solved": 1 if solved else 0, "detail": detail[-1500:]}))
