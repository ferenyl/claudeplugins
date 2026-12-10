Agent prompt: run drover.sh report as a command of its own, never chained after other commands.

v1 b4 rep1: `git commit && git push; drover.sh report …` was refused whole by the auto-mode classifier; the agent did not retry and the report never reached the drover. Reports chained after other commands: baseline 21, v1 15, v2 5 (perf field report_chained). On top of v2.
