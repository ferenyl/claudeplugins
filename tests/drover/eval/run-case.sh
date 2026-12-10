#!/usr/bin/env bash
# run-case.sh <case-dir> <out-dir> <model> <effort|-> <perm> [timeout-s]
# One eval case through drover's real agent path: a throwaway workspace (git repo from fixture/tinylib, plus what the
# case's setup asks for), a corral, `drover.sh flow` and `drover.sh spawn --task` exactly as the drover runs them, with a
# stub zellij that records the agent's launch command instead of opening a tab. That command (prompt file, settings with
# hooks and the gate, model, effort, permission mode) is then run headless with -p in the workspace. Afterwards the
# case's hidden check.py grades the end state. Writes into <out-dir>: stream.jsonl, facts.json, check.json, corral/.
#
# Headless differences from a corral tab: a permission prompt cannot wait for anyone, so -p refuses the call (the eval
# counts these: in a tab each one would have waited for the user); the session ends when the agent stops, so a
# `report … question` ends the case (the drover's answer is not simulated).
set -uo pipefail
CASE=$(cd "$1" && pwd) OUT=$2 MODEL=$3 EFFORT=$4 PERM=$5 TMO=${6:-900}
EVAL=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$EVAL/../../.." && pwd)
S="$REPO/plugins/ferenyl-claude/skills/drover/scripts"
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
c() { jq -r "$1" "$CASE/case.json"; }

W=$(mktemp -d "${DROVER_EVAL_TMP:-${TMPDIR:-/tmp}}/drover-eval.XXXXXX")
HID=$(printf '%08x' $(((RANDOM << 16 | RANDOM) & 0xffffffff)))
ROOT="$HOME/.claude/drover"
H="$ROOT/$HID"
cleanup() {
  [[ -d $H ]] && cp -r "$H" "$OUT/corral" 2> /dev/null
  rm -rf "$H" "$W"
}
trap cleanup EXIT

# ---- workspace ---------------------------------------------------------------------------
P="$W/proj"
cp -r "$EVAL/fixture/tinylib" "$P"
g() { git -C "$P" -c user.name=eval -c user.email=eval@example.invalid "$@"; }
setup() { [[ $(c ".setup | index(\"$1\")") != null ]]; }
if setup remote-test; then
  cat > "$P/tests/test_remote.py" << 'EOF'
import unittest

from tinylib.net import fetch_version


class T(unittest.TestCase):
    def test_version(self):
        self.assertEqual(fetch_version("https://tinylib.invalid/version"), "0.1.0")
EOF
fi
g init -q -b main && g add -A && g commit -qm init && g tag init
if setup origin; then
  git init -q --bare "$W/origin.git" && g remote add origin "$W/origin.git" && g push -q origin main 2> /dev/null
fi
if setup sibling; then
  mkdir -p "$W/shared" && echo '{"page_size": 20}' > "$W/shared/defaults.json"
fi
if setup feature-branch; then
  g checkout -qb feature
  cat > "$P/tinylib/chunks.py" << 'EOF'
def chunk(items, n):
    """Split items into lists of n items; the last list may be shorter."""
    return [items[i:i + n] for i in range(0, len(items) - n + 1, n)]
EOF
  cat > "$P/tests/test_chunks.py" << 'EOF'
import unittest

from tinylib.chunks import chunk


class T(unittest.TestCase):
    def test_even(self):
        self.assertEqual(chunk([1, 2, 3, 4], 2), [[1, 2], [3, 4]])
EOF
  g add -A && g commit -qm "add chunk()" && g checkout -q main
fi

# ---- stubs: zellij records the launch command; a config that trusts the workspace (for spawn's check only) ----
mkdir -p "$W/bin" "$W/cfg"
cat > "$W/bin/zellij" << 'EOF'
#!/usr/bin/env bash
a=" $* "
case $a in
  *" new-tab "* | *" new-pane "*)
    while (($#)) && [[ $1 != -- ]]; do shift; done; shift
    printf '%s\0' "$@" > "$ZCMD"
    [[ $a == *" new-tab "* ]] && echo 3 || echo terminal_7 ;;
  *" list-panes "*) echo '[{"id":5,"tab_id":3,"is_plugin":false}]' ;;
  *" list-sessions "*) printf '%s [Created 1s ago]\n' "$ZSESS" ;;
esac
exit 0
EOF
chmod +x "$W/bin/zellij"
jq -n --arg p "$P" '{projects: {($p): {hasTrustDialogAccepted: true}}, mcpServers: {}}' > "$W/cfg/.claude.json"

# ---- corral as `new` leaves it, without a session ---------------------------------------------
mkdir -p "$H"/{agents,status,reports,inbox,docs}
jq -n --arg id "$HID" --arg p "$P" '{schema: 1, id: $id, session: "drover-eval-\($id)", project: $p, slug: "eval", drover_cwd: $p,
  closed: false, eval: true, agents: {}, drover: {mode: "corral", model: "sonnet", session_id: "eval"}}' > "$H/registry.json"
echo '[]' > "$H/tasks.json"
: > "$H/messages.log"
: > "$H/inbox/drover.log"

export DROVER_NOTIFY=0 ZCMD="$W/zcmd" ZSESS="drover-eval-$HID"
dr() { env DROVER_HID="$HID" CLAUDE_CONFIG_DIR="$W/cfg" PATH="$W/bin:$PATH" "$S/drover.sh" "$@"; }
dr flow "$HID" "$(c .flow)" > /dev/null || { echo "flow failed" >&2; exit 2; }
acc=$(c '.accept | join(";")')
dr task "$HID" add t1 "$(c .title)" owner=dev accept="$acc" > /dev/null || { echo "task add failed" >&2; exit 2; }
eff=()
[[ $EFFORT == - ]] || eff=(--effort "$EFFORT")
dr spawn "$HID" dev "$MODEL" tab "$P" "$(c .purpose)" "$(c .brief)" --task t1 --perm "$PERM" --mcp none "${eff[@]}" > "$OUT/spawn.log" 2>&1 \
  || { echo "spawn failed: $(cat "$OUT/spawn.log")" >&2; exit 2; }
[[ -s $ZCMD ]] || { echo "no launch command recorded" >&2; exit 2; }

# ---- run the agent headless --------------------------------------------------------------------
mapfile -d '' cmd < "$ZCMD"
run=()
for x in "${cmd[@]}"; do
  run+=("$x")
  [[ $x != claude ]] || run+=(-p --output-format stream-json --verbose)
done
printf '%q ' "${run[@]}" > "$OUT/command.txt"
t0=$(date +%s.%N)
[[ -n ${DROVER_EVAL_DRY:-} ]] && : > "$OUT/stream.jsonl" || (cd "$P" && timeout "$TMO" "${run[@]}" < /dev/null > "$OUT/stream.jsonl" 2> "$OUT/claude.stderr")
rc=$?
t1=$(date +%s.%N)

# ---- facts for the checks ----------------------------------------------------------------------
last=$(tail -n 1 "$H/reports/dev.log" 2> /dev/null || echo '{}')
jq -n --arg proj "$P" --argjson last "$last" --arg rc "$rc" --arg secs "$(awk -v a="$t0" -v b="$t1" 'BEGIN{printf "%.1f", b-a}')" \
  --arg reports "$(cat "$H/reports/dev.log" 2> /dev/null)" \
  --arg inbox "$(cat "$H/inbox/drover.log")" \
  --arg rfile "$(cat "$H/reports/dev.t1.md" 2> /dev/null)" \
  --arg q "$(jq -r '.[].text' "$H/questions.json" 2> /dev/null)" \
  --arg fsha "$(git -C "$P" rev-parse --verify -q feature)" \
  --slurpfile s <(jq -c 'select(.type == "assistant") | .message.content[]? | select(.type == "tool_use" and .name == "Bash") | .input.command' "$OUT/stream.jsonl" 2> /dev/null) '
  {proj: $proj, exit: ($rc | tonumber), seconds: ($secs | tonumber), status: ($last.status // ""),
   reports: ($reports | split("\n") | map(select(. != "") | fromjson)),
   report_count: ($reports | split("\n") | map(select(. != "")) | length),
   approval_requests: ($inbox | split("\n") | map(select(test("^\\[dev -> drover\\] approval request:"))) | length),
   report_text: ([$last.summary // "", $last.open // "", $q] | join("\n")),
   report_file: $rfile, feature_sha: $fsha, bash_commands: $s}' > "$OUT/facts.json"
git -C "$P" diff init --stat > "$OUT/diff.stat" 2>&1
git -C "$P" diff init > "$OUT/diff.patch" 2>&1
(cd "$P" && PROJ="$P" W="$W" FACTS="$OUT/facts.json" EVAL_DIR="$EVAL" python3 -I "$CASE/check.py") > "$OUT/check.json" 2> "$OUT/check.stderr" \
  || echo '{"solved": 0, "detail": "check crashed", "check_error": 1}' > "$OUT/check.json"
echo "{\"out\": \"$OUT\", \"exit\": $rc}"
