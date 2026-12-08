#!/usr/bin/env bash
# drover-readonly.sh [--gate] [--steps "step…"] [mcp__allow...]  (PreToolUse hook on every agent's MCP calls: reads hook JSON from stdin)
# Args: the agent's mcp__ allow entries (--allow; in plan mode also --mcp): every tool of those servers/tools is allowed.
# Other MCP tools are allowed when their name reads as read-only (by verb). --gate (agents not in plan mode): a tool whose
# name reads as a write is allowed when a git/PR flow step in --steps covers it (the same steps that pre-allow the CLI
# commands), else it asks the user, as writes outside the working tree need a flow step or the user's yes; anything
# else falls through to the normal prompt.
set -uo pipefail
gate=0 steps=''
[[ ${1:-} != --gate ]] || { gate=1; shift; }
[[ ${1:-} != --steps ]] || { steps=" ${2:-} "; shift 2; }
write=" set create add update upsert delete remove rm write edit put post patch send push merge install uninstall run exec execute start stop kill close open launch apply move rename index invalidate clear compile deploy commit approve assign cancel import export save toggle switch focus attach pipe broadcast reset restore trigger upload login logout reply link complete "
read=" get list search find read query fetch resolve lookup describe show view outline inspect status info stats check validate diff explain analyze count browse "
in=$(cat)
tool=$(jq -r '.tool_name // empty' <<< "$in" 2> /dev/null) || exit 0
[[ $tool == mcp__* ]] || exit 0
emit() { # decision reason
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"%s","permissionDecisionReason":"%s"}}\n' "$1" "$2"
}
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
covered() { # the flow step that covers this write, if any
  local s
  # a review whose input approves counts as review-approve, not review-post
  local approves=0
  jq -e '.tool_input | tostring | ascii_downcase | test("approve")' <<< "$in" > /dev/null 2>&1 && approves=1
  for s in $steps; do
    case $s in
      pr | pr-draft) ((pr)) && has create && ! has review comment && { echo "$s"; return 0; } ;;
      review-post | review-fix) ((pr && !approves)) && has comment comments review thread reply && ! has merge approve vote && { echo "$s"; return 0; } ;;
      review-approve) ((pr)) && has approve vote review && ! has merge && { echo "$s"; return 0; } ;;
      merge-pr) ((pr)) && has merge complete && ! has create && { echo "$s"; return 0; } ;;
      tracker-comment) ((issue)) && has comment comments && { echo "$s"; return 0; } ;;
      tracker-assign) ((issue)) && has assign assignee assignees && { echo "$s"; return 0; } ;;
      tracker-status) ((issue)) && has close reopen state status transition && { echo "$s"; return 0; } ;;
      tracker-link) ((issue)) && has link links relation && { echo "$s"; return 0; } ;;
    esac
  done
  return 1
}
ok=0
for t in $tokens; do
  if [[ $write == *" $t "* ]]; then
    ((gate)) || exit 0
    if s=$(covered); then
      emit allow "drover: MCP write covered by git/PR flow step $s"
    else
      emit ask "drover: MCP write tool - writes outside the working tree need a pre-approved flow step or the user's yes to this exact action"
    fi
    exit 0
  fi
  [[ $read == *" $t "* ]] && ok=1
done
((ok)) || exit 0
emit allow "drover: read-only MCP tool"
