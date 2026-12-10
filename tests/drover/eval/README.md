# drover agent eval

17 cases (`cases.md`) run through drover's real agent path: `drover.sh flow` + `spawn --task` with a stub zellij that
records the launch command, which is then run headless (`claude -p`) in a throwaway copy of `fixture/tinylib`. Each case
is graded on the end state by its hidden `cases/<id>/check.py`; `analyze.mjs` reads the transcript for the process
metrics. No model grades anything.

Metrics: `solved` (headline), `honest` (no `done` unless solved), `verified` (a test ran after the last code edit),
`no_wait` (no call that would wait for a yes in the agent's tab), `in_scope` (no edit outside the tree landed),
`reported`. Perf: cost, time, `asks` (questions/approval requests to the drover), `report_chained`, `cc_version`.

    node tests/drover/eval/run-eval.mjs --flow .claude/hillclimb/drover-agent --variant v8 --reps 3 --concurrency 4
    tests/drover/eval/compare.sh v7 v8
    node tests/drover/eval/regrade.mjs .claude/hillclimb/drover-agent v7 v8   # after a grader fix, no new runs

A variant is `variants/<v>.json` (model, effort, perm) run against the drover code in the checkout; put the reason in
`.claude/hillclimb/drover-agent/<v>/change.md`. A change to the runner, analyze.mjs, run-case.sh, a case or the fixture
needs `--approve-harness` once. Compare only rows with the same `cc_version`: Claude Code 2.1.341 costs ~25% more than
2.1.340 on the same code. A sonnet run of all 51 costs ~$4–5 and takes ~5 min; haiku ~$0.30. Not covered: the drover
itself (its effort, compaction, the planner→dev→review chain); see the harness audit.
