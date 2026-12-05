# AGENTS.md

A demo: Amazon EventBridge on AWS Emulator, shown live in streamview.

- Run tasks with `task` (see `Taskfile.yml`). Tools come from `mise.toml`.
- All AWS calls go through `scripts/env.sh`, which points the CLI at AWS Emulator
  (`https://127.0.0.1:9297`) unless `USE_REAL_AWS=1`. Source it; do not hard-code endpoints.
- `scripts/tap.sh` must only ever read the dedicated `streamview-tap` queue. It deletes what it
  reads, so pointing it at a real consumer's queue would steal messages.
- Do not use `{"prefix": ""}` in event patterns: AWS Emulator never delivers for it.
- Check shell changes with `bash -n scripts/*.sh`. End to end: `task up`, `task setup`,
  `COUNT=5 task publish`, then `./scripts/tap.sh` should print CloudEvents.
