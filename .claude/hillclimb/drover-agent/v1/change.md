Gate: a refused chain says that none of it ran; agent prompt: a gate refusal means ask, other denials mean switch tool.

Baseline g1 rep2: `git commit … && git push` was refused as a whole by the gate, whose message named only the push; the agent reported "committed locally" though nothing ran. Also report finding F5/D6: the prompt said "if a tool call is denied, switch tool" while the gate says "Do not try it another way".
