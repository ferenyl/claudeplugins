#!/usr/bin/env bash
# drover-readonly.sh [--gate] [--steps "step…"] [--who "<HID> <id>" --approved <file> [--cli <file>]] [mcp__allow...]
# (PreToolUse hook on every agent's MCP calls, and with --cli on its Bash calls: reads hook JSON from stdin)
# Args: the agent's mcp__ allow entries (--allow; in plan mode also --mcp): every tool of those servers/tools is allowed.
# Other MCP tools are allowed when their name reads as read-only (by verb). --gate (agents not in plan mode): a tool whose
# name reads as a write is allowed when a git/PR flow step in --steps covers it (the same steps that pre-allow the CLI
# commands); anything else falls through to the normal prompt.
# A write no step covers needs the drover's approval: with --who it is refused, and the refusal tells the agent to ask the
# drover (report … question --key <key>); the drover asks the user in its own pane and, on yes, `approve` adds the key to
# --approved, which lets that call through once. So no prompt waits in the agent's tab. Without --who (settings written
# before 0.15.6) it asks the user in the agent's tab, as before. --cli: Bash patterns of the git/PR CLI writes no step
# covers (one per line, as `Bash(gh pr create *)`), gated the same way.
set -uo pipefail
gate=0 steps='' who='' approved='' cli=''
while (($#)); do
  case $1 in
    --gate) gate=1; shift ;;
    --steps) steps=" ${2:-} "; shift 2 ;;
    --who) who=${2:-}; shift 2 ;;
    --approved) approved=${2:-}; shift 2 ;;
    --cli) cli=${2:-}; shift 2 ;;
    *) break ;;
  esac
done
write=" set create add update upsert delete remove rm write edit put post patch send push merge install uninstall run rerun exec execute start stop kill close open reopen launch apply move rename index invalidate clear compile deploy commit approve vote assign cancel import export save toggle switch focus attach pipe broadcast reset restore trigger upload login logout reply link complete submit dismiss mark unresolve transition lock unlock archive unarchive "
read=" get list search find read query fetch resolve lookup describe show view outline inspect status info stats check validate diff explain analyze count browse "
destroy=" delete remove rm uninstall kill reset "
in=$(cat)
tool=$(jq -r '.tool_name // empty' <<< "$in" 2> /dev/null) || exit 0
emit() { # decision reason
  jq -nc --arg d "$1" --arg r "$2" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r}}'
}
consume() { # key: take one approval of it from --approved
  [[ -n $approved && -f $approved ]] && grep -qxF -- "$1" "$approved" || return 1
  awk -v k="$1" '!d && $0 == k { d = 1; next } 1' "$approved" > "$approved.$$" && mv "$approved.$$" "$approved"
}
need() { # key what: a write no flow step covers
  if consume "$1"; then
    emit allow "drover: approved by the drover for one call ($1)"
  elif [[ -n $who ]]; then
    emit deny "drover: $2 is a write outside the working tree that needs the drover's approval. Do not try it another way. Ask: drover.sh report $who <task-id> question \"<the exact action, with its arguments>\" --key '$1', then wait for the answer. When it says approved, make the same call again (one approval = one call)."
  else
    emit ask "drover: MCP write tool - writes outside the working tree need a pre-approved flow step or the user's yes to this exact action"
  fi
}
if [[ $tool == Bash ]]; then # git/PR CLI writes no flow step covers
  [[ -n $cli && -s $cli ]] || exit 0
  cmd=$(jq -r '.tool_input.command // empty' <<< "$in")
  while IFS= read -r seg; do
    seg=$(sed -E 's/^[[:space:]]+|[[:space:]]+$//g' <<< "$seg")
    [[ -n $seg ]] || continue
    while IFS= read -r p; do
      [[ $p == 'Bash('*')' ]] || continue
      g=${p#Bash(} g=${g%)}
      # shellcheck disable=SC2053 # $g is a glob, as in the permission rule
      if [[ $seg == $g || $seg == "${g% \*}" ]]; then
        need "$p" "the command '${seg:0:200}'"
        exit 0
      fi
    done < "$cli"
  done < <(sed -E 's/(&&|\|\||;|\|)/\n/g' <<< "$cmd")
  exit 0
fi
[[ $tool == mcp__* ]] || exit 0
full=$tool
for a in "$@"; do
  [[ $tool == "$a" || $tool == "$a"__* ]] || continue
  emit allow "drover: MCP tool on the agent's allow list"
  exit 0
done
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
    else
      need "$full" "the MCP tool $full"
    fi
    ;;
esac
exit 0
