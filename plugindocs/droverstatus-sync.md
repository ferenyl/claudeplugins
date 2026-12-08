# Data to mirror in droverstatus

droverstatus (the web GUI for drover) reads the same corral state as the dashboard. This file lists data that drover
added or changed, so droverstatus can show it too. Remove an entry once droverstatus covers it.

## drover 0.15.0 (harness-audit branch)

| What | Where | Format | Suggested in droverstatus |
|---|---|---|---|
| Agent effort | `registry.json` → `.agents.<id>.effort` | optional string: `low` `medium` `high` `xhigh` `max`; missing = Claude Code's default | Show next to model/perm in the agent list |
| Agent effort on the dashboard | `drover-dashboard.sh` agent row (also `status`, `catchup`) | the purpose column's bracket becomes `[mcp=<servers> effort=<level>]`; ` effort=…` only when set | If droverstatus parses the dashboard text instead of `registry.json`, allow the extra field |
| Token usage per agent | `drover.sh usage <HID>` (live, from each agent's transcript: `status/<id>.json` → `.transcript_path`) | table: agent, input, cache_write, cache_read, output, requests | A usage panel per corral; cost = each column × its price |
| Token usage of killed agents | `reports/usage.log` (appended by `kill`) | JSON lines: `{"agent","input","cache_write","cache_read","output","requests","at"}` | Include in the usage panel as "(killed)" |

Behaviour that droverstatus users may notice (no new data): agents that are not planners are now asked before MCP
write tools (create/update/merge/…), so they show `blocked` (inbox line `[<id> -> drover] blocked: needs input/approval`)
where they used to write without asking. Writes the effective git/PR flow covers stay pre-allowed (0.15.1); the hook's
reason in the agent's transcript names the step (`drover: MCP write covered by git/PR flow step pr`).
