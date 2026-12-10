#!/usr/bin/env bash
# tests/drover/run.sh — offline tests for the drover scripts: a temporary HOME, a stub zellij that logs its
# arguments, no claude process is started and nothing outside the temp dir is touched.
# Usage: tests/drover/run.sh [name-filter]
set -uo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
S="$REPO/plugins/ferenyl-claude/skills/drover/scripts"
FILTER=${1:-}
PASS=0 FAIL=0 FAILED=()

T=$(mktemp -d "${TMPDIR:-/tmp}/drover-test.XXXXXX")
cleanup() {
  local h
  for h in $(cat "$T/hids" 2> /dev/null); do # corrals made by `new` (tests run in subshells: a file, not a variable)
    [[ $h =~ ^[0-9a-f]{8}$ ]] || continue
    HOME="$T/home" "$S/drover-ghost.sh" stop "$h" > /dev/null 2>&1 || true
    pkill -f "drover-ghost.sh watch $h" 2> /dev/null || true # the watcher of a test corral (its HID exists only in this temp HOME)
  done
  rm -rf "$T"
}
trap cleanup EXIT

# ---- environment -------------------------------------------------------------
export HOME="$T/home" CLAUDE_CONFIG_DIR="$T/home" DROVER_NOTIFY=0
unset DROVER_AGENT DROVER_SESSION_ID DROVER_TRANSCRIPT ZELLIJ ZELLIJ_PANE_ID ZELLIJ_SESSION_NAME CLAUDE_ENV_FILE
mkdir -p "$HOME/.claude/drover" "$T/bin" "$T/proj"
cat > "$T/bin/zellij" << 'EOF'
#!/usr/bin/env bash
# stub: log the call, answer the queries drover.sh makes
printf '%s\n' "$*" >> "$ZLOG"
a=" $* "
case $a in
  *" list-sessions "*) printf '%s [Created 1s ago]\n' $(cat "$ZSESS" 2> /dev/null) ;;
  *" new-tab "*) echo 3 ;;
  *" new-pane "*) echo terminal_7 ;;
  *" list-panes "*) echo '[{"id":5,"tab_id":3,"is_plugin":false}]' ;;
  *" list-tabs "*) echo '[{"tab_id":0,"name":"corral","position":0},{"tab_id":1,"name":"drover","position":1}]' ;;
  *" list-clients "*) printf 'CLIENT_ID\n1\n2\n' ;;
  *" dump-screen "*) ;;
esac
exit 0
EOF
chmod +x "$T/bin/zellij"
export PATH="$T/bin:$PATH" ZLOG="$T/zellij.log" ZSESS="$T/sessions"
jq -n --arg p "$T/proj" '{projects: {($p): {hasTrustDialogAccepted: true}}, mcpServers: {gh: {command: "gh-mcp"}, tr: {command: "tr-mcp"}}}' > "$HOME/.claude.json"

D() { "$S/drover.sh" "$@"; }
# corral <HID>: a corral fixture as `new` leaves it, without a zellij session
corral() {
  local h="$HOME/.claude/drover/$1"
  mkdir -p "$h"/{agents,status,reports,inbox,docs}
  jq -n --arg id "$1" --arg p "$T/proj" '{schema: 1, id: $id, session: "corral-t-\($id)", project: $p, slug: "t", drover_cwd: $p, closed: false,
    agents: {}, drover: {mode: "corral", model: "sonnet", session_id: "dsid"}}' > "$h/registry.json"
  echo '[]' > "$h/tasks.json"
  : > "$h/messages.log"
  : > "$h/inbox/drover.log"
  echo "corral-t-$1" >> "$ZSESS"
}
reg() { cat "$HOME/.claude/drover/$1/registry.json"; }
settings() { cat "$HOME/.claude/drover/$1/agents/$2.settings.json"; }
idle() { jq -n '{state: "idle", since: "x", ts: 0, session_id: "sid-'"$2"'"}' > "$HOME/.claude/drover/$1/status/$2.json"; }

# ---- assertions --------------------------------------------------------------
CUR=''
ok() { :; }
fail() { echo "    FAIL [$CUR]: $*"; touch "$T/failed"; return 1; }
assert() { "$@" || fail "$*"; }
has() { grep -qF -- "$2" <<< "$1" || fail "expected '$2' in: ${1:0:400}"; }
hasnt() { ! grep -qF -- "$2" <<< "$1" || fail "did not expect '$2' in: ${1:0:400}"; }
jtrue() { jq -e "$2" <<< "$1" > /dev/null || fail "jq $2 on: ${1:0:400}"; }
run_test() {
  local name=$1
  [[ -z $FILTER || $name == *$FILTER* ]] || return 0
  CUR=$name
  export DROVER_HID=$(printf '%08x' $((RANDOM * RANDOM)))
  : > "$ZLOG"
  rm -f "$T/failed"
  corral "$DROVER_HID"
  # set -e does not apply inside an `if` condition: every assertion records its failure in $T/failed
  if ( "t_$name" ) 2> "$T/stderr" && [[ ! -e $T/failed ]]; then
    PASS=$((PASS + 1)); echo "ok   $name"
  else
    FAIL=$((FAIL + 1)); FAILED+=("$name"); echo "FAIL $name"; sed 's/^/    stderr: /' "$T/stderr" | tail -n 8
  fi
}

# ---- tests: existing behaviour (must keep working) -----------------------------
t_spawn_basic() {
  local H=$DROVER_HID out s r
  out=$(D spawn "$H" dev sonnet tab "$T/proj" "implement" "do it" 2> /dev/null)
  has "$out" "dev terminal_5 (tab 3, sonnet)"
  s=$(settings "$H" dev)
  jtrue "$s" '.hooks.UserPromptSubmit and .hooks.Stop and .hooks.Notification and .hooks.PostToolUse'
  jtrue "$s" '.permissions.allow | index("Bash(drover.sh send *)") and index("Bash(drover.sh report *)")'
  jtrue "$s" '(.permissions.allow | any(startswith("mcp__"))) | not'
  r=$(reg "$H")
  jtrue "$r" '.agents.dev | .model == "sonnet" and .pane_id == "terminal_5" and .tab_id == 3'
  has "$(cat "$ZLOG")" "claude --model sonnet --settings"
  has "$(cat "$HOME/.claude/drover/$H/agents/dev.prompt.md")" "You are agent dev in drover $H"
}
t_spawn_rejects() {
  local H=$DROVER_HID
  ! D spawn "$H" drover sonnet tab "$T/proj" p t 2> /dev/null || fail "id drover accepted"
  ! D spawn "$H" Bad sonnet tab "$T/proj" p t 2> /dev/null || fail "bad id accepted"
  ! D spawn "$H" x sonnet tab "$T/proj" p t --mcp nosuch 2> /dev/null || fail "unknown mcp accepted"
  mkdir -p "$T/untrusted"
  D spawn "$H" y sonnet tab "$T/untrusted" p t 2> /dev/null; [[ $? == 3 ]] || fail "untrusted dir not exit 3"
}
t_spawn_outside_refused() {
  local H=$DROVER_HID
  ! DROVER_HID= D spawn "$H" dev sonnet tab "$T/proj" p t 2> /dev/null || fail "spawn from outside the drover pane accepted"
}
t_tasks_and_report() {
  local H=$DROVER_HID out
  D spawn "$H" dev sonnet tab "$T/proj" p t > /dev/null 2>&1
  D task "$H" add t1 "first" owner=dev accept="tests pass" > /dev/null
  D task "$H" add t2 "second" depends=t1 > /dev/null
  out=$(D task "$H" next); has "$out" t1; hasnt "$out" t2
  DROVER_AGENT=1 D report "$H" dev t1 done "all good" > /dev/null
  out=$(D task "$H" next); has "$out" t2
  has "$(cat "$HOME/.claude/drover/$H/inbox/drover.log")" "[dev -> drover] report: t1 done — all good"
}
t_task_hints() {
  local H=$DROVER_HID out
  D task "$H" add t1 "x" > /dev/null
  D task "$H" set t1 attempts+ > /dev/null
  out=$(D task "$H" set t1 attempts+); has "$out" "hint: suggest the next larger model"
  out=$(D task "$H" set t1 attempts+); has "$out" "max attempts: ask the user"
}
t_send_queues_when_blocked() {
  local H=$DROVER_HID
  D spawn "$H" dev sonnet tab "$T/proj" p t > /dev/null 2>&1
  jq -n '{state: "blocked"}' > "$HOME/.claude/drover/$H/status/dev.json"
  D send "$H" dev drover "hello" 2> /dev/null
  has "$(cat "$HOME/.claude/drover/$H/queue/dev.txt")" "hello"
}
t_readonly_plan_mode() {
  local out
  out=$(echo '{"tool_name":"mcp__gh__list_issues"}' | "$S/drover-readonly.sh"); has "$out" '"allow"'
  out=$(echo '{"tool_name":"mcp__gh__create_pull_request"}' | "$S/drover-readonly.sh"); [[ -z $out ]] || fail "write tool not passed through: $out"
  out=$(echo '{"tool_name":"mcp__gh__create_pull_request"}' | "$S/drover-readonly.sh" mcp__gh); has "$out" '"allow"'
  out=$(echo '{"tool_name":"Bash"}' | "$S/drover-readonly.sh"); [[ -z $out ]] || fail "non-MCP tool touched"
}
t_context_hook_startup() {
  local H=$DROVER_HID out
  out=$(echo '{"cwd":"'"$T/proj"'","session_id":"dsid","transcript_path":"'"$T/none.jsonl"'","source":"startup"}' | "$S/drover-context.sh")
  has "$out" "Active drover $H"
  has "$out" "re-arm the inbox Monitor"
}

# ---- tests: changes from the harness audit ------------------------------------
t_readonly_gate() { # F3
  local out
  out=$(echo '{"tool_name":"mcp__gh__create_pull_request"}' | "$S/drover-readonly.sh" --gate); has "$out" '"permissionDecision":"ask"'
  out=$(echo '{"tool_name":"mcp__gh__mergePullRequest"}' | "$S/drover-readonly.sh" --gate); has "$out" '"ask"'
  out=$(echo '{"tool_name":"mcp__gh__get_issue"}' | "$S/drover-readonly.sh" --gate); has "$out" '"allow"'
  out=$(echo '{"tool_name":"mcp__gh__batch"}' | "$S/drover-readonly.sh" --gate); [[ -z $out ]] || fail "unknown verb not passed through: $out"
  out=$(echo '{"tool_name":"mcp__gh__create_pull_request"}' | "$S/drover-readonly.sh" --gate mcp__gh__create_pull_request); has "$out" '"allow"'
}
t_gate_flow_steps() { # F3 decision A: flow steps pre-approve the matching MCP writes
  local out g=("$S/drover-readonly.sh" --gate --steps "commit push pr review-post tracker-comment")
  dec() { jq -nc --arg t "$1" --argjson i "${2:-null}" '{tool_name: $t, tool_input: ($i // {})}' | "${g[@]}" | jq -r '.hookSpecificOutput.permissionDecision // empty'; }
  [[ $(dec mcp__github__create_pull_request) == allow ]] || fail "create_pull_request under pr"
  [[ $(dec mcp__ado__repo_create_pull_request) == allow ]] || fail "azure create pr under pr"
  [[ $(dec mcp__gitlab__create_merge_request) == allow ]] || fail "gitlab create mr under pr"
  [[ $(dec mcp__github__add_pull_request_review_comment) == allow ]] || fail "review comment under review-post"
  [[ $(dec mcp__github__create_pull_request_review '{"event":"COMMENT"}') == allow ]] || fail "review COMMENT under review-post"
  [[ $(dec mcp__github__create_pull_request_review '{"event":"APPROVE"}') == ask ]] || fail "approving review allowed without review-approve"
  [[ $(dec mcp__github__merge_pull_request) == ask ]] || fail "merge allowed without merge-pr"
  [[ $(dec mcp__ado__wit_add_work_item_comment) == allow ]] || fail "work item comment under tracker-comment"
  [[ $(dec mcp__github__update_issue) == ask ]] || fail "issue update allowed without tracker-status/assign"
  [[ $(dec mcp__context7__resolve_library_id) == allow ]] || fail "read tool resolve_* not allowed"
  [[ $(echo '{"tool_name":"mcp__github__merge_pull_request"}' | "$S/drover-readonly.sh" --gate --steps "full merge-pr" | jq -r .hookSpecificOutput.permissionDecision) == allow ]] || fail "merge under merge-pr"
  [[ $(echo '{"tool_name":"mcp__gitlab__create_merge_request"}' | "$S/drover-readonly.sh" --gate --steps "merge-pr" | jq -r .hookSpecificOutput.permissionDecision) == ask ]] || fail "create mr counted as merge-pr"
}
t_gate_leading_verb() { # the first verb decides: object names (merge request, commit, index) are no writes; flow steps never cover a delete
  local g=("$S/drover-readonly.sh" --gate --steps "pr review-post review-approve merge-pr tracker-comment tracker-link")
  dec() { jq -nc --arg t "$1" '{tool_name: $t, tool_input: {}}' | "${g[@]}" | jq -r '.hookSpecificOutput.permissionDecision // empty'; }
  [[ $(dec mcp__github__get_commit) == allow ]] || fail "get_commit not read"
  [[ $(dec mcp__gitlab__get_merge_request) == allow ]] || fail "get_merge_request not read"
  [[ $(dec mcp__gitlab__list_merge_requests) == allow ]] || fail "list_merge_requests not read"
  [[ $(dec mcp__trace__get_index_health) == allow ]] || fail "get_index_health not read"
  [[ $(dec mcp__gitlab__delete_merge_request) == ask ]] || fail "delete_merge_request covered by merge-pr"
  [[ $(dec mcp__gitlab__update_merge_request) == ask ]] || fail "update_merge_request covered by merge-pr"
  [[ $(dec mcp__gitlab__merge_merge_request) == allow ]] || fail "gitlab merge not under merge-pr"
  [[ $(dec mcp__gitlab__approve_merge_request) == allow ]] || fail "gitlab approve not under review-approve"
  [[ $(dec mcp__gitlab__create_merge_request_note) == allow ]] || fail "mr note not under review-post"
  [[ $(jq -nc '{tool_name: "mcp__gitlab__create_merge_request_note"}' | "$S/drover-readonly.sh" --gate --steps "pr" | jq -r .hookSpecificOutput.permissionDecision) == ask ]] || fail "mr note counted as pr"
  [[ $(jq -nc '{tool_name: "mcp__ado__repo_create_pull_request_thread"}' | "$S/drover-readonly.sh" --gate --steps "pr" | jq -r .hookSpecificOutput.permissionDecision) == ask ]] || fail "pr thread counted as pr"
  [[ $(dec mcp__github__delete_issue_comment) == ask ]] || fail "delete_issue_comment covered by tracker-comment"
  [[ $(dec mcp__github__delete_pending_pull_request_review) == ask ]] || fail "delete review covered by review-post"
  [[ $(dec mcp__ado__wit_remove_work_item_link) == ask ]] || fail "remove link covered by tracker-link"
  [[ $(dec mcp__github__resolve_review_thread) == ask ]] || fail "resolve_review_thread read as read-only"
  [[ $(dec mcp__claude-artifacts__resolve_comment) == ask ]] || fail "resolve_comment read as read-only"
  [[ $(dec mcp__github__mark_all_notifications_read) == ask ]] || fail "mark_all_notifications_read read as read-only"
  [[ $(dec mcp__context7__resolve-library-id) == allow ]] || fail "resolve-library-id not read"
}
t_spawn_flow_steps_in_gate() { # the agent's gate gets the corral's flow steps
  local H=$DROVER_HID
  D flow "$H" pr > /dev/null
  D spawn "$H" dev sonnet tab "$T/proj" p t --mcp gh > /dev/null 2>&1
  jtrue "$(settings "$H" dev)" '.hooks.PreToolUse[0].hooks[0].command | test("--steps.*commit push pr")'
}
t_spawn_mcp_gated() { # F3: agents that can write get no whole-server allow, and the gate
  local H=$DROVER_HID s
  D spawn "$H" dev sonnet tab "$T/proj" p t --mcp gh > /dev/null 2>&1
  s=$(settings "$H" dev)
  jtrue "$s" '(.permissions.allow | index("mcp__gh")) | not'
  jtrue "$s" '.hooks.PreToolUse[0].hooks[0].command | test("drover-readonly.sh.? .?--gate")'
  jtrue "$(cat "$HOME/.claude/drover/$H/agents/dev.mcp.json")" '.mcpServers | keys == ["gh"]'
  D spawn "$H" dev2 sonnet tab "$T/proj" p t --mcp gh --allow "mcp__gh__create_pull_request" > /dev/null 2>&1
  jtrue "$(settings "$H" dev2)" '.hooks.PreToolUse[0].hooks[0].command | test("mcp__gh__create_pull_request")'
}
t_spawn_mcp_plan() { # F3: planners keep the whole-server allow (0.14.14 behaviour)
  local H=$DROVER_HID s
  D spawn "$H" planner opus tab "$T/proj" p t --perm plan --mcp gh > /dev/null 2>&1
  s=$(settings "$H" planner)
  jtrue "$s" '.permissions.allow | index("mcp__gh") and index("Read")'
  jtrue "$s" '.hooks.PreToolUse[0].hooks[0].command | (test("--gate") | not) and test("mcp__gh")'
}
t_context_hook_compact() { # F5
  local H=$DROVER_HID out
  : > "$T/d.jsonl"
  out=$(echo '{"cwd":"'"$T/proj"'","session_id":"dsid","transcript_path":"'"$T/d.jsonl"'","source":"compact"}' | "$S/drover-context.sh")
  has "$out" "keeps running after /compact"
  hasnt "$out" "re-arm the inbox Monitor"
}
t_effort() { # F8
  local H=$DROVER_HID
  ! D spawn "$H" bad sonnet tab "$T/proj" p t --effort huge 2> /dev/null || fail "bad effort accepted"
  D spawn "$H" dev haiku tab "$T/proj" p t --effort low > /dev/null 2>&1
  jtrue "$(reg "$H")" '.agents.dev.effort == "low"'
  has "$(grep new-tab "$ZLOG")" "--effort low"
  D spawn "$H" dev2 sonnet tab "$T/proj" p t > /dev/null 2>&1
  hasnt "$(grep new-tab "$ZLOG" | tail -n 1)" "--effort"
  has "$(D status "$H")" "effort=low"
}
t_effort_survives_relaunch() { # F8: perm relaunches with --resume
  local H=$DROVER_HID
  D spawn "$H" dev sonnet tab "$T/proj" p t --effort medium > /dev/null 2>&1
  idle "$H" dev
  : > "$ZLOG"
  D perm "$H" dev auto > /dev/null 2>&1
  has "$(grep new-pane "$ZLOG")" "--effort medium"
  has "$(grep new-pane "$ZLOG")" "--resume sid-dev"
}
t_usage() { # F6
  local H=$DROVER_HID out tp="$T/dev.jsonl"
  {
    echo '{"type":"assistant","message":{"id":"m1","usage":{"input_tokens":10,"cache_creation_input_tokens":100,"cache_read_input_tokens":0,"output_tokens":5}}}'
    echo '{"type":"assistant","message":{"id":"m1","usage":{"input_tokens":10,"cache_creation_input_tokens":100,"cache_read_input_tokens":0,"output_tokens":5}}}'
    echo '{"type":"assistant","message":{"id":"m2","usage":{"input_tokens":2,"cache_creation_input_tokens":0,"cache_read_input_tokens":300,"output_tokens":7}}}'
    echo '{"type":"user","message":{"content":"x"}}'
    printf '%s' '{"type":"assistant","message":{"id":"m3","usa' # the agent is still writing this line
  } > "$tp"
  D spawn "$H" dev sonnet tab "$T/proj" p t > /dev/null 2>&1
  jq -n --arg t "$tp" '{state: "idle", transcript_path: $t}' > "$HOME/.claude/drover/$H/status/dev.json"
  out=$(D usage "$H")
  has "$out" "input"
  grep -qE '^dev +live +12 +100 +300 +12 +2$' <<< "$out" || fail "usage row: $out"
  # no usage.log yet (nothing killed, cleared or closed): the dashboard's cached table still fills
  [[ ! -e $HOME/.claude/drover/$H/reports/usage.log ]] || fail "usage.log exists too early"
  D usage "$H" > /dev/null || fail "usage fails without usage.log"
  has "$(D usage "$H" --cached)" "TOTAL"
  # a /clear moves the agent to a new transcript: the status hook keeps the old one's usage, the sum spans both
  echo '{"type":"assistant","message":{"id":"n1","usage":{"input_tokens":1,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":1}}}' > "$T/dev2.jsonl"
  jq -n --arg t "$T/dev2.jsonl" '{transcript_path: $t}' | "$S/drover-status.sh" busy "$HOME/.claude/drover/$H/status/dev.json" > /dev/null
  out=$(D usage "$H")
  grep -qE '^dev +live +13 +100 +300 +13 +3$' <<< "$out" || fail "usage after /clear: $out"
  grep -qE '^TOTAL +13 ' <<< "$out" || fail "usage total: $out"
  has "$(D usage "$H" --cached)" "TOTAL"
  [[ $(D usage "$H" --json | jq -c '.[0] | [.agent, .state, .input, .requests]') == '["dev","live",13,3]' ]] || fail "usage --json: $(D usage "$H" --json)"
  jq -n --arg t "$T/dev2.jsonl" '{state: "idle", transcript_path: $t}' > "$HOME/.claude/drover/$H/status/dev.json"
  D kill "$H" dev > /dev/null 2>&1
  grep -qE '"agent":"dev".*"input":1,.*"kind":"killed"' "$HOME/.claude/drover/$H/reports/usage.log" || fail "usage.log: $(cat "$HOME/.claude/drover/$H/reports/usage.log" 2> /dev/null)"
  out=$(D usage "$H"); grep -qE '^dev +killed +13 ' <<< "$out" || fail "usage after kill: $out"
  has "$("$S/drover-dashboard.sh" "$H")" "== usage"
  # a closed corral counts only usage.log: the drover's status file outlives close, and close already kept its usage
  jq -n --arg t "$T/dev2.jsonl" '{state: "idle", transcript_path: $t}' > "$HOME/.claude/drover/$H/status/drover.json"
  echo '{"agent":"drover","input":5,"cache_write":0,"cache_read":0,"output":5,"requests":1,"kind":"closed"}' >> "$HOME/.claude/drover/$H/reports/usage.log"
  jq '.closed = true' "$HOME/.claude/drover/$H/registry.json" > "$T/reg.json" && mv "$T/reg.json" "$HOME/.claude/drover/$H/registry.json"
  out=$(D usage "$H"); grep -qE '^drover +closed +5 ' <<< "$out" || fail "closed corral usage: $out"
}
t_task_hint_model_switch() { # F2
  local H=$DROVER_HID out
  D task "$H" add t1 "x" > /dev/null
  D task "$H" set t1 attempts+ > /dev/null
  out=$(D task "$H" set t1 attempts+); has "$out" "uncached"
}
newcorral() { # stderr of `new` (the launcher), HID registered for cleanup
  local out err
  out=$(cd "$T/proj" && DROVER_HID= "$S/drover.sh" new t "$T/proj" "$@" 2> "$T/new.err") || true
  err=$(cat "$T/new.err")
  sed -n 's/^HID=//p' <<< "$out" >> "$T/hids"
  printf '%s' "$err"
}
t_fork_warning() { # F1
  local err
  echo '{"type":"assistant","message":{"model":"claude-opus-5-5","id":"a"}}' > "$T/launch-opus.jsonl"
  echo '{"type":"assistant","message":{"model":"claude-sonnet-5-5","id":"a"}}' > "$T/launch-sonnet.jsonl"
  err=$(DROVER_SESSION_ID=lsid DROVER_TRANSCRIPT="$T/launch-opus.jsonl" newcorral --fork)
  has "$err" "warning: --fork from claude-opus-5-5"
  err=$(DROVER_SESSION_ID=lsid DROVER_TRANSCRIPT="$T/launch-sonnet.jsonl" newcorral --fork)
  hasnt "$err" "warning: --fork"
  err=$(DROVER_SESSION_ID=lsid DROVER_TRANSCRIPT="$T/launch-opus.jsonl" newcorral)
  hasnt "$err" "warning: --fork"
}
t_plugin_dir() { # a corral started from a checkout runs the drover on that checkout's plugin (skill + hooks), not the installed one
  local h
  newcorral > /dev/null
  h=$(tail -n 1 "$T/hids")
  grep -q "pdir=$(printf %q "$(cd "$S/../../.." && pwd)")" "$T/home/.claude/drover/$h/drover-launch.sh" || fail "launch script lacks this checkout's plugin dir"
  grep -q 'cmd+=(--plugin-dir "$pdir")' "$T/home/.claude/drover/$h/drover-launch.sh" || fail "no --plugin-dir in the launch command"
}
t_trust_nested_repo() { # Claude Code keys trust on the repo root; a repo nested in a trusted dir/repo is not trusted, a plain subdir of a trusted repo is
  local H=$DROVER_HID n="$T/proj/nested"
  mkdir -p "$n" "$T/proj/sub" && git -C "$n" init -q
  D spawn "$H" a sonnet tab "$n" p t 2> /dev/null; [[ $? == 3 ]] || fail "nested repo under a trusted dir counted as trusted"
  D spawn "$H" b sonnet tab "$T/proj/sub" p t > /dev/null 2>&1 || fail "plain subdir of a trusted dir refused"
  D spawn "$H" c sonnet tab "$n" p t --trust > /dev/null 2>&1 || fail "--trust on nested repo failed"
  jq -e --arg d "$n" '.projects[$d].hasTrustDialogAccepted == true' "$HOME/.claude.json" > /dev/null || fail "--trust did not key the nested repo's root"
}
t_gate_drover_approval() { # an uncovered write is refused with the way to ask the drover; approve lets that one call through once
  local H=$DROVER_HID s cmd out ap
  ap="$HOME/.claude/drover/$H/agents/dev.approved"
  D task "$H" add t1 "x" owner=dev > /dev/null
  D spawn "$H" dev sonnet tab "$T/proj" p t --mcp gh > /dev/null 2>&1
  s=$(settings "$H" dev)
  jtrue "$s" '.permissions.ask == []'
  jtrue "$s" '.hooks.PreToolUse[0].matcher | test("Bash")'
  cmd=$(jq -r '.hooks.PreToolUse[0].hooks[0].command' <<< "$s")
  out=$(echo '{"tool_name":"mcp__gh__add_issue_comment","tool_input":{}}' | eval "$cmd")
  has "$out" '"permissionDecision":"deny"'
  has "$out" "report $H dev <task-id> question"
  has "$out" "--key 'mcp__gh__add_issue_comment'"
  out=$(echo '{"tool_name":"Bash","tool_input":{"command":"cd x && gh pr create --fill"}}' | eval "$cmd")
  has "$out" '"permissionDecision":"deny"'
  has "$out" "--key 'Bash(gh pr create *)'"
  out=$(echo '{"tool_name":"Bash","tool_input":{"command":"git status"}}' | eval "$cmd"); has "$out" '"permissionDecision":"allow"'
  DROVER_AGENT=1 D report "$H" dev t1 question "comment on issue 3" --key mcp__gh__add_issue_comment > /dev/null
  has "$(cat "$HOME/.claude/drover/$H/inbox/drover.log")" "approval request: t1"
  D approve "$H" t1 "one comment on issue 3" > /dev/null
  has "$(cat "$ap")" "mcp__gh__add_issue_comment"
  out=$(echo '{"tool_name":"mcp__gh__add_issue_comment","tool_input":{}}' | eval "$cmd"); has "$out" '"permissionDecision":"allow"'
  out=$(echo '{"tool_name":"mcp__gh__add_issue_comment","tool_input":{}}' | eval "$cmd"); has "$out" '"permissionDecision":"deny"'
  jq -e 'length == 0' "$HOME/.claude/drover/$H/questions.json" > /dev/null || fail "approval request not closed"
}
t_gate_chain() { # an approved part of a chain does not carry the rest; releases are gated in every mode; nothing is used up on a refusal
  local H=$DROVER_HID s cmd out ap b
  ap="$HOME/.claude/drover/$H/agents/dev.approved"
  D task "$H" add t1 "x" owner=dev > /dev/null
  D spawn "$H" dev sonnet tab "$T/proj" p t --perm auto > /dev/null 2>&1
  s=$(settings "$H" dev)
  cmd=$(jq -r '.hooks.PreToolUse[0].hooks[0].command' <<< "$s")
  b() { jq -n --arg c "$1" '{tool_name: "Bash", tool_input: {command: $c}}' | eval "$cmd"; }
  printf 'once\tBash(git commit *)\n' > "$ap"
  out=$(b 'git commit -q -m x && git push origin main; gh release create v1 --generate-notes')
  has "$out" '"permissionDecision":"deny"'
  has "$out" "--key 'Bash(git push *)'"
  has "$out" "None of this command ran" # the agent must not take the commit before the push as done
  has "$(cat "$ap")" "Bash(git commit *)" # the refused chain used up nothing
  printf 'task\tt1\tBash(git push *)\n' >> "$ap"
  out=$(b 'git commit -q -m x && git push origin main; gh release create v1 --generate-notes')
  has "$out" "--key 'Bash(gh release *)'"
  out=$(b 'git commit -q -m x && git push origin main')
  has "$out" '"permissionDecision":"allow"'
  [[ $(cat "$ap") != *"once"* ]] || fail "once-approval not used up: $(cat "$ap")"
  out=$(b 'gh release create v1'); has "$out" '"permissionDecision":"deny"'
  hasnt "$out" "None of this command ran" # a single command: nothing to say about other parts
  out=$(b 'gh api repos/o/r/issues/1/comments -f body=x'); has "$out" '"permissionDecision":"deny"'
  out=$(b 'npm test'); [[ -z $out ]] || fail "auto mode: a plain command is the classifier's: $out"
}
t_gate_prompting_mode_bash() { # in acceptEdits a command no rule covers goes to the drover; reads and allowed commands pass; --task lasts until the report
  local H=$DROVER_HID s cmd out
  D task "$H" add t1 "x" owner=dev > /dev/null
  D spawn "$H" dev sonnet tab "$T/proj" p t --perm acceptEdits --allow "Bash(npm test *)" > /dev/null 2>&1
  s=$(settings "$H" dev)
  cmd=$(jq -r '.hooks.PreToolUse[0].hooks[0].command' <<< "$s")
  b() { local r; r=$(jq -nc --arg c "$1" --arg d "$T/proj" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' | eval "$cmd" | jq -r '.hookSpecificOutput.permissionDecision'); echo "${r:-none}"; }
  [[ $(b 'ls -la | grep x 2>/dev/null') == allow ]] || fail "plain read not allowed"
  [[ $(b 'grep -E "a|b" f') == allow ]] || fail "quoted pipe split the command"
  [[ $(b 'npm test -- --ci') == allow ]] || fail "--allow rule not honoured"
  [[ $(b 'git add b.txt') == allow ]] || fail "git add (index only) sent to the drover"
  [[ $(b 'cargo build --release') == deny ]] || fail "uncovered command not sent to the drover"
  [[ $(b 'cat f > /tmp/x') == deny ]] || fail "read with a redirect passed"
  [[ $(b $'cat <<EOF > /tmp/x\nhi\nEOF') == deny ]] || fail "heredoc redirect passed"
  DROVER_AGENT=1 D report "$H" dev t1 question "cargo build" --key 'Bash(cargo build *)' > /dev/null
  D approve "$H" t1 "builds" --task > /dev/null
  [[ $(b 'cargo build') == allow && $(b 'cargo build --release') == allow ]] || fail "task approval not lasting"
  DROVER_AGENT=1 D report "$H" dev t1 done "ok" > /dev/null
  [[ $(b 'cargo build') == deny ]] || fail "task approval outlived the task"
  [[ $(jq -nc --arg d "$T/proj" '{tool_name: "mcp__ha__batch", cwd: $d}' | eval "$cmd" | jq -r .hookSpecificOutput.permissionDecision) == deny ]] || fail "unknown MCP verb not sent to the drover"
  idle "$H" dev
  D perm "$H" dev auto > /dev/null 2>&1
  cmd=$(jq -r '.hooks.PreToolUse[0].hooks[0].command' <<< "$(settings "$H" dev)")
  [[ $(b 'cargo build') == none ]] || fail "auto mode: command not left to the classifier"
}
t_drover_stop_needs_monitor() { # a drover turn may not end without an inbox watcher; once per stop
  local H=$DROVER_HID f out
  f="$HOME/.claude/drover/$H/status/drover.json"
  rm -f "$HOME/.claude/drover/$H/inbox/pid"
  out=$(echo '{"stop_hook_active":false}' | "$S/drover-status.sh" idle "$f")
  has "$out" '"decision":"block"'
  has "$out" "drover.sh inbox $H"
  echo '{}' | "$S/drover-status.sh" busy "$f" > /dev/null
  out=$(echo '{"stop_hook_active":true}' | "$S/drover-status.sh" idle "$f"); [[ -z $out ]] || fail "blocked twice: $out"
  echo '{}' | "$S/drover-status.sh" busy "$f" > /dev/null
  echo "$$" > "$HOME/.claude/drover/$H/inbox/pid" # this shell is no inbox watcher
  out=$(echo '{}' | "$S/drover-status.sh" idle "$f"); has "$out" '"decision":"block"'
}
t_kill_untrusts_repo_key() { # kill removes the trust drover added under the repo root's key, once no live agent shares it
  local H=$DROVER_HID n="$T/proj/kr" w
  mkdir -p "$n/sub" && git -C "$n" init -q
  D spawn "$H" a sonnet tab "$n" p t --trust > /dev/null 2>&1 || fail "--trust spawn failed"
  D spawn "$H" b sonnet tab "$n/sub" p t > /dev/null 2>&1 || fail "second agent in the same repo refused"
  D kill "$H" a > /dev/null 2>&1
  jq -e --arg d "$n" '.projects[$d].hasTrustDialogAccepted == true' "$HOME/.claude.json" > /dev/null || fail "trust removed while agent b still works in the repo"
  D kill "$H" b > /dev/null 2>&1
  w=$(jq -r --arg d "$n" '.projects[$d] // empty' "$HOME/.claude.json")
  [[ -z $w ]] || fail "trust drover added under $n left after the last agent was killed"
}
t_perm_switch_drops_mcp_allow() { # a planner switched to a writing mode loses its whole-server MCP allow and gets the gate
  local H=$DROVER_HID s
  D spawn "$H" planner opus tab "$T/proj" p t --perm plan --mcp gh > /dev/null 2>&1
  jtrue "$(settings "$H" planner)" '.permissions.allow | index("mcp__gh")'
  idle "$H" planner
  D perm "$H" planner acceptEdits > /dev/null 2>&1
  s=$(settings "$H" planner)
  jtrue "$s" '(.permissions.allow | index("mcp__gh")) | not'
  jtrue "$s" '.hooks.PreToolUse[0].hooks[0].command | test("--gate") and (test("mcp__gh") | not)'
}
t_new_untrusted_note() { # new from an untrusted directory says the drover waits on the trust dialog
  local err out
  mkdir -p "$T/untrusted-new"
  out=$(cd "$T/untrusted-new" && DROVER_HID= "$S/drover.sh" new u "$T/proj" 2> "$T/new.err") || true
  sed -n 's/^HID=//p' <<< "$out" >> "$T/hids"
  has "$(cat "$T/new.err")" "does not trust $T/untrusted-new"
  err=$(newcorral)
  hasnt "$err" "does not trust"
}
t_gate_edit_outside() { # file tools outside the agent's dir and corral folder go to the drover (auto mode included); approve lets one through
  local H=$DROVER_HID s cmd out ap
  ap="$HOME/.claude/drover/$H/agents/dev.approved"
  mkdir -p "$T/sib"
  D task "$H" add t1 "x" owner=dev > /dev/null
  D spawn "$H" dev sonnet tab "$T/proj" p t --perm auto > /dev/null 2>&1
  s=$(settings "$H" dev)
  jtrue "$s" '.hooks.PreToolUse[0].matcher | test("Edit")'
  cmd=$(jq -r '.hooks.PreToolUse[0].hooks[0].command' <<< "$s")
  e() { local r; r=$(jq -nc --arg t "$1" --arg f "$2" --arg d "$T/proj" '{tool_name: $t, tool_input: {file_path: $f}, cwd: $d}' | eval "$cmd" | jq -r '.hookSpecificOutput.permissionDecision'); echo "${r:-none}"; }
  [[ $(e Edit "$T/proj/a.py") == none ]] || fail "edit inside the working dir touched"
  [[ $(e Write "sub/b.py") == none ]] || fail "relative path inside touched"
  [[ $(e Write "$HOME/.claude/drover/$H/reports/dev.t1.md") == none ]] || fail "corral folder refused"
  [[ $(e Edit "$T/sib/c.json") == deny ]] || fail "edit outside not refused"
  [[ $(e Edit "$T/proj/../sib/c.json") == deny ]] || fail "../ escape not refused"
  out=$(jq -nc --arg f "$T/sib/c.json" '{tool_name: "Write", tool_input: {file_path: $f}}' | eval "$cmd")
  has "$out" "--key 'Edit($T/sib/c.json)'"
  DROVER_AGENT=1 D report "$H" dev t1 question "edit sib" --key "Edit($T/sib/c.json)" > /dev/null
  D approve "$H" t1 "one edit" > /dev/null
  [[ $(e Edit "$T/sib/c.json") == allow ]] || fail "approved edit not let through"
  [[ $(e Edit "$T/sib/c.json") == deny ]] || fail "once-approval not used up"
  D spawn "$H" planner opus tab "$T/proj" p t --perm plan > /dev/null 2>&1
  jtrue "$(settings "$H" planner)" '.hooks.PreToolUse[0].matcher | test("Edit") | not'
}
t_report_clip() { # a cut summary says so and names the file with the whole text
  local H=$DROVER_HID long
  long=$(printf 'x%.0s' $(seq 200))
  D spawn "$H" dev sonnet tab "$T/proj" p t > /dev/null 2>&1
  D task "$H" add t1 "x" owner=dev > /dev/null
  DROVER_AGENT=1 D report "$H" dev t1 done "$long" > /dev/null
  has "$(tail -n 1 "$HOME/.claude/drover/$H/inbox/drover.log")" "… [cut; whole: $HOME/.claude/drover/$H/reports/dev.json]"
  DROVER_AGENT=1 D report "$H" dev t1 done "short" > /dev/null
  hasnt "$(tail -n 1 "$HOME/.claude/drover/$H/inbox/drover.log")" "[cut;"
}
t_shellcheck() { # no new warnings (baseline on main: 5 lines with SC codes at -S warning)
  local n
  command -v shellcheck > /dev/null || return 0
  n=$(cd "$S" && shellcheck -x -S warning ./*.sh | grep -c 'SC[0-9]')
  ((n <= 5)) || fail "shellcheck warnings: $n (baseline 5)"
}

for f in $(declare -F | awk '{print $3}' | grep '^t_' | sed 's/^t_//'); do run_test "$f"; done
echo
echo "passed $PASS, failed $FAIL${FAILED:+: ${FAILED[*]}}"
((FAIL == 0))
