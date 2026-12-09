#!/usr/bin/env bash
# drover-status.sh <state> <file>  (hook: reads hook JSON from stdin)
# state: busy | idle | blocked | unblock (busy only if currently blocked)
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
s=$1 f=$2
t0=$(date +%s%N) # event order: a hook process that lost the race must not overwrite a later event
id=$(basename "$f" .json) h=$(dirname "$(dirname "$f")")
in=$(cat)
if [[ $s == unblock ]]; then
  [[ $(jq -r .state "$f" 2> /dev/null) == blocked ]] || exit 0
  s=busy
fi
# one writer per status file: the previous state comes out of the lock, the new one goes in via a private temp file
ps=$(
  exec 8> "$f.lock"
  flock 8
  p=$(jq -ce '[.state, .since, (.ts // 0), .session_id, .transcript_path, .cwd]' "$f" 2> /dev/null) || p='[null,null,0,null,null,null]'
  if [[ $s != blocked ]] && (($(jq -r '.[2]' <<< "$p") > t0)); then echo stale; exit 0; fi # a later event is already recorded
  t=$(mktemp "$f.XXXXXX")
  if jq -c --arg s "$s" --argjson p "$p" --argjson ts "$t0" \
    '{state: $s, session_id: (.session_id // $p[3]), transcript_path: (.transcript_path // $p[4]), cwd: (.cwd // $p[5]), at: (now | todate), ts: $ts,
      since: (if $p[0] == $s and $p[1] then $p[1] else (now | todate) end)}' <<< "$in" > "$t"; then mv "$t" "$f"; else rm -f "$t"; fi
  jq -r '"\(.[0] // "")\t\(.[4] // "")"' <<< "$p"
)
[[ $ps != stale ]] || exit 0 # no side effects for a discarded event
IFS=$'\t' read -r ps ptp <<< "$ps"
hid=$(basename "$h")
ntp=$(jq -r '.transcript_path // empty' <<< "$in")
if [[ -n $ptp && -n $ntp && $ptp != "$ntp" && -f $ptp ]]; then # a /clear started a new transcript: keep the old one's usage
  "$(dirname "$0")/drover.sh" _bank "$hid" "$id" cleared "$ptp" > /dev/null 2>&1 || true
fi
if [[ $s == busy && $ps == blocked && -s $h/queue/$id.txt ]]; then # nothing flushes queued messages by itself
  echo "[drover-sh -> drover] $id unblocked, $(wc -l < "$h/queue/$id.txt") queued message(s): drover.sh flush $hid $id" >> "$h/inbox/drover.log"
fi
if [[ $s == idle && $ps != idle && $id != drover && -f $h/tasks.json ]]; then # a Stop without a report leaves the drover waiting
  rat=$(jq -r '.at // empty' "$h/reports/$id.json" 2> /dev/null || true)
  # an answered question is not a report
  if [[ $(jq -r .status "$h/reports/$id.json" 2> /dev/null) == question ]] && ! jq -e --arg a "$id" 'any(.[]?; .agent == $a)' "$h/questions.json" > /dev/null 2>&1; then rat=; fi
  for tid in $(jq -r --arg o "$id" --arg r "$rat" '.[]? | select(.owner == $o and .state == "in_progress" and ($r < (.started_at // ""))) | .id' "$h/tasks.json" 2> /dev/null || true); do
    w="[drover-sh -> drover] $id idle, task $tid has no report (may wait on a background task: read once before acting)"
    tail -n 50 "$h/inbox/drover.log" 2> /dev/null | grep -qxF "$w" || echo "$w" >> "$h/inbox/drover.log" # once per task
  done
fi
if [[ $s == blocked && $ps != blocked ]]; then # once until it is unblocked
  [[ $id == drover ]] || echo "[$id -> drover] blocked: needs input/approval" >> "$h/inbox/drover.log"
  notify "drover: $id blocked" "needs input/approval"
fi
if [[ $s == idle && $ps != idle && $id == drover && ${DROVER_COMPACT_AT:-120000} != 0 && -n ${ZELLIJ_PANE_ID:-} ]]; then # detached: it waits for the turn to end
  setsid -f "$(dirname "$0")/drover.sh" _compact "$hid" "terminal_$ZELLIJ_PANE_ID" > /dev/null 2>&1 < /dev/null || true
fi
# story mode: blocked/unblocked agents move their stories in and out of waiting-for-user
[[ $1 == busy || ! -f $h/stories.json ]] || "$(dirname "$0")/drover-story.sh" "$(basename "$h")" derive > /dev/null 2>&1 || true
# the drover's inbox Monitor ends after 30 minutes (and on /clear): a drover turn may not end without one watching,
# or agents' reports wait unseen. Once per stop (stop_hook_active): no loop if re-arming fails.
if [[ $s == idle && $id == drover && -f $h/registry.json ]] && [[ $(jq -r '.stop_hook_active // false' <<< "$in" 2> /dev/null) != true ]]; then
  wp=$(cat "$h/inbox/pid" 2> /dev/null || true)
  if [[ ! $wp =~ ^[0-9]+$ ]] || ! grep -q "drover.sh inbox $hid" < <(tr '\0' ' ' < "/proc/$wp/cmdline" 2> /dev/null); then
    unread=$(($(wc -l < "$h/inbox/drover.log" 2> /dev/null || echo 0) - $(cat "$h/inbox/offset" 2> /dev/null || echo 0)))
    jq -nc --arg r "drover: the inbox Monitor is not running ($((unread > 0 ? unread : 0)) unread inbox line(s)). Run drover.sh catchup $hid, then re-arm it with the Monitor tool (never Bash run_in_background): drover.sh inbox $hid, timeout_ms 1800000." \
      '{decision: "block", reason: $r}'
  fi
fi
