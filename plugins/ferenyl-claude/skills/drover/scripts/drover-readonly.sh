#!/usr/bin/env bash
# drover-readonly.sh [--gate] [--steps "step…"] [--who "<HID> <id>" [--home <dir>] --approved <file> [--cli <file>] [--mode <perm>] [--settings <file>]] [mcp__allow...]
# (PreToolUse hook on every agent's MCP calls, and for agents that can write on their Bash calls: reads hook JSON from stdin)
# Args: the agent's mcp__ allow entries (--allow; in plan mode also --mcp): every tool of those servers/tools is allowed.
# Other MCP tools are allowed when their name reads as read-only (by verb). --gate (agents not in plan mode): a tool whose
# name reads as a write is allowed when a git/PR flow step in --steps covers it (the same steps that pre-allow the CLI
# commands), or when an allow rule of the user's own names that exact tool.
# What would otherwise wait for a yes in the agent's tab goes to the drover instead: with --who the call is refused, and
# the refusal tells the agent to ask the drover (report … question --key <key>); the drover asks the user in its own pane
# and, on yes, `approve` records the key in --approved (once, N times, for the task or for the agent's life).
#   - a write no flow step covers (MCP, or a git/PR CLI command listed in --cli), in every mode;
#   - in modes that prompt (--mode acceptEdits/default, or the hook input's permission_mode): a Bash command that no allow
#     rule (the agent's --settings, the user's, the project's) covers and that is not a plain read, and an MCP tool whose
#     name has no known verb.
# Without --who (settings written before 0.15.6) an uncovered MCP write asks the user in the agent's tab, as before.
set -uo pipefail
gate=0 steps='' who='' home='' approved='' cli='' mode='' settings=''
while (($#)); do
  case $1 in
    --gate) gate=1; shift ;;
    --steps) steps=" ${2:-} "; shift 2 ;;
    --who) who=${2:-}; shift 2 ;;
    --home) home=${2:-}; shift 2 ;;
    --approved) approved=${2:-}; shift 2 ;;
    --cli) cli=${2:-}; shift 2 ;;
    --mode) mode=${2:-}; shift 2 ;;
    --settings) settings=${2:-}; shift 2 ;;
    *) break ;;
  esac
done
write=" set create add update upsert delete remove rm write edit put post patch send push merge install uninstall run rerun exec execute start stop kill close open reopen launch apply move rename index invalidate clear compile deploy commit approve vote assign cancel import export save toggle switch focus attach pipe broadcast reset restore trigger upload login logout reply link complete submit dismiss mark unresolve transition lock unlock archive unarchive "
read=" get list search find read query fetch resolve lookup describe show view outline inspect status info stats check validate diff explain analyze count browse "
destroy=" delete remove rm uninstall kill reset "
in=$(cat)
tool=$(jq -r '.tool_name // empty' <<< "$in" 2> /dev/null) || exit 0
mode=$(jq -r --arg m "$mode" '.permission_mode // $m' <<< "$in" 2> /dev/null || echo "$mode")
prompts=0 # does Claude Code ask the user for a call no rule allows, in this mode?
[[ -z $who || ! $mode =~ ^(|default|acceptEdits)$ ]] || prompts=1
emit() { # decision reason
  jq -nc --arg d "$1" --arg r "$2" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r}}'
}
granted() { # key: an approval of it from --approved (lines: once<TAB>key, task<TAB>tid<TAB>key, always<TAB>key); a once is used up
  [[ -n $approved && -f $approved ]] || return 1
  awk -F '\t' -v k="$1" '($1 == "always" && $2 == k) || ($1 == "task" && $3 == k) { found = 1 } END { exit !found }' "$approved" && return 0
  awk -F '\t' -v k="$1" '$1 == "once" && $2 == k { found = 1 } END { exit !found }' "$approved" || return 1
  awk -F '\t' -v k="$1" '!d && $1 == "once" && $2 == k { d = 1; next } 1' "$approved" > "$approved.$$" && mv "$approved.$$" "$approved"
}
held() { # key: an approval of it exists (like granted, but a once is not used up)
  [[ -n $approved && -f $approved ]] || return 1
  awk -F '\t' -v k="$1" '($1 == "always" && $2 == k) || ($1 == "task" && $3 == k) || ($1 == "once" && $2 == k) { found = 1 } END { exit !found }' "$approved"
}
need() { # key what why: a call that needs the drover's approval
  if granted "$1"; then
    emit allow "drover: approved by the drover ($1)"
  elif [[ -n $who ]]; then
    emit deny "drover: $2 $3, so it needs the drover's approval (no prompt waits in this tab).${chain:+ $chain} Do not try it another way. Ask: drover.sh report $who <task-id> question \"<the exact action, with its arguments, and why>\" --key '$1', then wait for the answer. When it says approved, make the same call again."
  else
    emit ask "drover: MCP write tool - writes outside the working tree need a pre-approved flow step or the user's yes to this exact action"
  fi
}
rules_loaded=0 rules='' chain=''
rules() { # allow|deny|ask: those rules in effect: the agent's settings, the user's, the project's (cwd and repo root)
  ((rules_loaded)) || {
    local cwd root f fs=("$settings" "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json")
    cwd=$(jq -r '.cwd // empty' <<< "$in")
    root=$(git -C "${cwd:-.}" rev-parse --show-toplevel 2> /dev/null || true)
    for f in "$cwd" "$root"; do [[ -z $f ]] || fs+=("$f/.claude/settings.json" "$f/.claude/settings.local.json"); done
    rules=$(for f in "${fs[@]}"; do [[ -n $f && -f $f ]] && jq -r '.permissions | to_entries[] | select(.key | IN("allow", "deny", "ask")) | .key as $k | .value[]? | "\($k)\t\(.)"' "$f" 2> /dev/null; done)
    rules_loaded=1
  }
  awk -F '\t' -v k="$1" '$1 == k { print $2 }' <<< "$rules"
}
bash_rule() { # allow|deny|ask segment: a rule of that kind covers it (Bash, Bash(cmd), Bash(prefix *), Bash(prefix:*), globs)
  local r g
  while IFS= read -r r; do
    [[ $r == Bash ]] && return 0
    [[ $r == 'Bash('*')' ]] || continue
    g=${r#Bash(} g=${g%)}
    if [[ $g == *:\* ]]; then [[ $2 == "${g%:\*}" || $2 == "${g%:\*}"[[:space:]]* ]] && return 0; continue; fi
    # shellcheck disable=SC2053 # $g is a glob, as in the permission rule
    [[ $2 == $g || $2 == "${g% \*}" ]] && return 0
  done < <(rules "$1")
  return 1
}
plain_read() { # segment: a command that only reads, with no redirect or substitution that could do more
  local w1 w2 s
  s=$(sed -E 's/[0-9&]?>[[:space:]]*\/dev\/null//g; s/[0-9]?>&[0-9]//g' <<< "$1") # redirects to /dev/null or between streams write nothing
  [[ $s != *'$('* && $s != *'`'* && $s != *'>'* && $s != *'<('* ]] || return 1
  read -r w1 w2 _ <<< "$1"
  case $w1 in
    cd | ls | pwd | cat | head | tail | wc | grep | egrep | rg | fd | which | type | file | stat | du | df | tree | echo | printf | true | false | test | '[' | diff | cmp | uniq | cut | tr | jq | date | basename | dirname | realpath | readlink) return 0 ;;
    find) [[ " $1 " != *' -exec'* && " $1 " != *' -ok'* && " $1 " != *' -delete '* && " $1 " != *' -fprint'* ]] && return 0 ;;
    sort) [[ " $1 " != *' -o'* && " $1 " != *' --output'* ]] && return 0 ;;
    # git reads, and git add/mv/stash (index and working tree only, nothing leaves the checkout); commit and push are flow steps
    git) case $w2 in status | diff | log | show | rev-parse | ls-files | blame | grep | describe | shortlog | add | mv | stash) return 0 ;; esac ;;
  esac
  return 1
}
bash_key() { # segment: the approval key for the command, as an allow rule: Bash(<cmd> <subcommand> *) or Bash(<cmd> *)
  local w1 w2 a
  set -f
  # shellcheck disable=SC2086 # split into words, no globbing
  set -- $1
  set +f
  while (($#)) && [[ $1 == [A-Za-z_]*=* ]]; do shift; done # leading VAR=value
  w1=${1:-} w2=${2:-}
  if [[ $w2 =~ ^[a-z][a-z0-9:_-]*$ ]]; then a="$w1 $w2"; else a=$w1; fi
  printf 'Bash(%s *)' "$a"
}
split_cmd() { # command: its simple commands, one per line: split on && || ; | & and newlines outside quotes; a heredoc's body is skipped
  awk -v sq="'" 'BEGIN { RS = "\001" } {
    n = length($0); q = ""; cur = ""
    for (i = 1; i <= n; i++) {
      c = substr($0, i, 1); c2 = substr($0, i, 2)
      if (q != "") { if (c == "\\" && q == "\"") { cur = cur c substr($0, i + 1, 1); i++; continue } if (c == q) q = ""; cur = cur c; continue }
      if (c == "\\") { cur = cur c substr($0, i + 1, 1); i++; continue }
      if (c == "\"" || c == sq) { q = c; cur = cur c; continue }
      if (c2 == "<<") { j = index(substr($0, i), "\n"); cur = cur (j ? substr($0, i, j - 1) : substr($0, i)); break } # the rest of its line (a redirect) counts
      if (c2 == "&&" || c2 == "||") { print cur; cur = ""; i++; continue }
      if (c == ";" || c == "|" || c == "\n" || (c == "&" && substr($0, i - 1, 1) != ">" && substr($0, i + 1, 1) != ">")) { print cur; cur = ""; continue }
      cur = cur c
    }
    print cur
  }' <<< "$1" | sed -E 's/^[[:space:](]+|[[:space:])]+$//g' | grep .
}
if [[ $tool =~ ^(Edit|Write|MultiEdit|NotebookEdit)$ ]]; then
  # file tools outside the agent's working directory and its corral folder go to the drover: neither the prompt's rule
  # nor auto mode stops them (an agent on haiku edited a sibling repo's file in auto mode)
  [[ -n $who && -n $home ]] || exit 0
  fp=$(jq -r '.tool_input.file_path // .tool_input.notebook_path // empty' <<< "$in")
  [[ -n $fp ]] || exit 0
  [[ $fp == /* ]] || fp="$(jq -r '.cwd // empty' <<< "$in")/$fp"
  fp=$(realpath -m -- "$fp")
  below() { local d; d=$(realpath -m -- "$2"); [[ $1 == "$d" || $1 == "$d"/* ]]; }
  for d in "$home" "$(dirname "$(dirname "$approved")")" "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"; do # the corral folder; Claude Code's own memory
    [[ -z $d ]] || ! below "$fp" "$d" || exit 0
  done
  need "Edit($fp)" "the edit of $fp" "is outside your working directory ($home)"
  exit 0
fi
if [[ $tool == Bash ]]; then
  [[ -n $who ]] || exit 0
  cmd=$(jq -r '.tool_input.command // empty' <<< "$in")
  segs=$(split_cmd "$cmd")
  # a refused chain runs no part of it: say so, or the agent takes the parts before the refused one as done
  chain=''
  (($(grep -c . <<< "$segs") < 2)) || chain="None of this command ran, not even its other parts: run the parts that need no approval as a command of their own."
  # git/PR CLI writes no flow step covers (and remote writes none ever covers): gated in every mode, ahead of any allow
  # rule. Every part of a chain is checked: an approval of one part (git commit) must not carry the rest (git push,
  # gh release create). Nothing is used up until every part has passed.
  keys='' done_segs=''
  while IFS= read -r seg; do
    [[ -n $cli && -s $cli && -n $seg ]] || continue
    while IFS= read -r p; do
      [[ $p == 'Bash('*')' ]] || continue
      g=${p#Bash(} g=${g%)}
      # shellcheck disable=SC2053 # $g is a glob, as in the permission rule
      if [[ $seg == $g || $seg == "${g% \*}" ]]; then
        held "$p" || { need "$p" "the command '${seg:0:200}'" "is a write outside the working tree that no flow step covers"; exit 0; }
        keys+=$p$'\n' done_segs+=$seg$'\n'
        break
      fi
    done < "$cli"
  done <<< "$segs"
  while IFS= read -r p; do [[ -z $p ]] || granted "$p" || true; done <<< "$keys" # use up once-approvals now that all passed
  approved_seg() { [[ -n $done_segs ]] && grep -qxF -- "$1" <<< "$done_segs"; }
  if ((!prompts)); then # auto/bypass: the classifier judges the rest; allow outright only if the rest only reads
    [[ -n $keys ]] || exit 0
    while IFS= read -r seg; do [[ -z $seg ]] || approved_seg "$seg" || plain_read "$seg" || exit 0; done <<< "$segs"
    emit allow "drover: approved by the drover ($(grep . <<< "$keys" | tr '\n' ' '))"
    exit 0
  fi
  while IFS= read -r seg; do # a deny or ask rule of the user's stays theirs: Claude Code applies it
    [[ -z $seg ]] || ! { bash_rule deny "$seg" || bash_rule ask "$seg"; } || exit 0
  done <<< "$segs"
  while IFS= read -r seg; do # the first command no rule covers would wait for a yes in this tab
    [[ -n $seg ]] || continue
    approved_seg "$seg" || plain_read "$seg" || bash_rule allow "$seg" || granted "$(bash_key "$seg")" ||
      { need "$(bash_key "$seg")" "the command '${seg:0:200}'" "is not pre-allowed for this agent"; exit 0; }
  done <<< "$segs"
  emit allow "drover: read-only or allowed commands" # so a read Claude Code would not allow by itself asks no one
  exit 0
fi
[[ $tool == mcp__* ]] || exit 0
full=$tool
for a in "$@"; do
  [[ $tool == "$a" || $tool == "$a"__* ]] || continue
  emit allow "drover: MCP tool on the agent's allow list"
  exit 0
done
mcp_allowed() { # tool [server-wide=0]: an allow rule names the tool (or, with server-wide=1, its whole server)
  local r srv=${1%__*}
  while IFS= read -r r; do
    [[ $r == "$1" ]] && return 0
    [[ ${2:-0} == 1 && ($r == "$srv" || $r == "$srv"__\*) ]] && return 0
  done < <(rules allow)
  return 1
}
tool=${tool##*__}
tokens=" $(sed -E 's/([a-z0-9])([A-Z])/\1 \2/g; s/[^A-Za-z0-9]+/ /g' <<< "$tool" | tr '[:upper:]' '[:lower:]' | xargs) "
has() { local w; for w in "$@"; do [[ $tokens == *" $w "* ]] && return 0; done; return 1; }
# objects the tool acts on (tool names differ per server: create_pull_request, createPullRequest, repo_create_pull_request, create_merge_request, wit_add_work_item_comment, …)
pr=0 issue=0
{ has pull && has request; } || has pr pullrequest mr mergerequest || { has merge && has request; } && pr=1
has issue issues workitem wit || { has work && has item; } && issue=1
# the verb is the first token that is one ("merge request" / "pull request" name the object, not a merge):
# get_merge_request reads, delete_merge_request writes, mark_all_notifications_read writes
verb='' kind=''
for t in $(sed -E 's/ merge requests? / mergerequest /g; s/ pull requests? / pullrequest /g' <<< "$tokens"); do
  if [[ $write == *" $t "* ]]; then verb=$t kind=w; break; fi
  if [[ $read == *" $t "* ]]; then verb=$t kind=r; break; fi
done
# resolving a review thread or comment changes it; resolve_library_id only looks something up
[[ $verb != resolve ]] || ! has comment comments thread threads review reviews discussion discussions conversation || kind=w
is() { [[ " $* " == *" $verb "* ]]; }
covered() { # the flow step that covers this write, if any: the step's object and the verb it may use; never a delete
  local s
  [[ $destroy != *" $verb "* ]] || return 1
  # a review whose input approves counts as review-approve, not review-post
  local approves=0
  jq -e '.tool_input | tostring | ascii_downcase | test("approve")' <<< "$in" > /dev/null 2>&1 && approves=1
  for s in $steps; do
    case $s in
      pr | pr-draft) ((pr)) && is create open && ! has review reviews comment comments note notes thread threads discussion discussions reply && { echo "$s"; return 0; } ;;
      review-post | review-fix) ((pr && !approves)) && is create add post reply submit write && has comment comments review thread threads reply note notes discussion discussions && ! has approve vote && { echo "$s"; return 0; } ;;
      review-approve) ((pr)) && { is approve vote || { is create submit write add && has review; }; } && { echo "$s"; return 0; } ;;
      merge-pr) ((pr)) && is merge complete && { echo "$s"; return 0; } ;;
      tracker-comment) ((issue)) && is add create post reply write && has comment comments note notes && { echo "$s"; return 0; } ;;
      tracker-assign) ((issue)) && is assign add update set && has assign assignee assignees && { echo "$s"; return 0; } ;;
      tracker-status) ((issue)) && is close reopen update set transition && has close reopen state status transition && { echo "$s"; return 0; } ;;
      tracker-link) ((issue)) && is add create link set update && has link links relation relations && { echo "$s"; return 0; } ;;
    esac
  done
  return 1
}
case $kind in
  r) emit allow "drover: read-only MCP tool" ;;
  w)
    ((gate)) || exit 0
    if s=$(covered); then
      emit allow "drover: MCP write covered by git/PR flow step $s"
    elif [[ -n $who ]] && mcp_allowed "$full"; then # the user's own rule names this exact tool: their yes
      exit 0
    else
      need "$full" "the MCP tool $full" "is a write outside the working tree that no step of the git/PR flow covers"
    fi
    ;;
  *) # no known verb: let the user's rules decide; where that would prompt in this tab, ask the drover
    ((prompts)) || exit 0
    mcp_allowed "$full" 1 && exit 0
    need "$full" "the MCP tool $full" "has a name drover cannot read as read-only"
    ;;
esac
exit 0
