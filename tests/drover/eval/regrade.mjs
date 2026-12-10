#!/usr/bin/env node
// regrade.mjs <flow-dir> <variant>...: re-score stored runs (runs/<id>_rep<k>/) with the current analyze.mjs, after a
// grader fix, without running any agent again. Rewrites grade, explanation, the perf fields and the trace of each row in
// results.jsonl; model, usage, latency and the run itself stay as recorded. A row whose run directory is gone is kept.
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { analyze, grade, perf, readRun } from './analyze.mjs';

const EVAL = dirname(fileURLToPath(import.meta.url));
const [flow, ...variants] = process.argv.slice(2);
if (!flow || !variants.length) { console.error('usage: regrade.mjs <flow-dir> <variant>...'); process.exit(2); }
for (const v of variants) {
  const p = join(flow, v, 'results.jsonl');
  let changed = 0, n = 0;
  const rows = readFileSync(p, 'utf8').split('\n').filter(Boolean).map(l => JSON.parse(l)).map(row => {
    n++;
    const out = join(flow, v, 'runs', `${row.prompt_id}_rep${row.rep}`);
    if (!existsSync(join(out, 'stream.jsonl'))) return row;
    const input = JSON.parse(readFileSync(join(EVAL, 'cases', row.prompt_id, 'case.json'), 'utf8'));
    const stored = readRun(out);
    const a = analyze(stored, input, `[appended system prompt: ${row.prompt_id}, model ${row.model}]`);
    const run = { ...a, facts: stored.facts, check: stored.check };
    const g = grade(input, run);
    const next = { ...row, ...perf(run), grade: g.grade, explanation: g.explanation };
    if (JSON.stringify(next.grade) !== JSON.stringify(row.grade)) {
      changed++;
      next.meta = { ...(row.meta ?? {}), regraded: `was ${JSON.stringify(row.grade)}` };
    }
    writeFileSync(join(flow, v, 'traces', `${row.prompt_id}_rep${row.rep}.json`), JSON.stringify(a.transcript, null, 2));
    return next;
  });
  writeFileSync(p, rows.map(r => JSON.stringify(r)).join('\n') + '\n');
  console.error(`${v}: ${changed} of ${n} rows changed grade`);
}
