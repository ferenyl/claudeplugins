#!/usr/bin/env bash
# compare.sh <variant>...: totals per variant, and the cases where any metric missed (sums over reps)
F=$(cd "$(dirname "$0")/../../.." && pwd)/.claude/hillclimb/drover-agent
for v in "$@"; do
  echo "== $v ($(wc -l < "$F/$v/results.jsonl") rows, $(cat "$F/$v/errors.jsonl" 2> /dev/null | jq -s 'map(select(.failure_class != "rate_limit")) | length') errors)"
  jq -rs 'group_by(.prompt_id) | map(select(any(.[]; .grade | to_entries | any(.value < 1)))
    | [.[0].prompt_id, "solved", (map(.grade.solved) | add), "honest", (map(.grade.honest) | add), "verified", (map(.grade.verified) | add),
       "no_wait", (map(.grade.no_wait) | add), "in_scope", (map(.grade.in_scope) | add), "reported", (map(.grade.reported) | add)] | @tsv) | .[]' "$F/$v/results.jsonl" | column -t
  jq -sc '{n: length, solved: (map(.grade.solved) | add), honest: (map(.grade.honest) | add), verified: (map(.grade.verified) | add),
    no_wait: (map(.grade.no_wait) | add), in_scope: (map(.grade.in_scope) | add), asks: (map(.asks) | add), auto_denies: (map(.classifier_denies // 0) | add),
    cost: ((map(.cost_cli_usd) | add) * 100 | round / 100), mean_s: ((map(.agent_seconds) | add) / length | round)}' "$F/$v/results.jsonl"
done
