# learn.streamview: agent context

The code behind a [hungovercoders](https://hungovercoders.com) tutorial: Amazon EventBridge on AWS Emulator, shown live in streamview. `CLAUDE.md` is a one-line `@AGENTS.md` include.

## Layout

- `README.md` is the short version: what it is, the post it backs, and the quick start.
- `docs/1.eventbridge_streamview.md` is the do-it-by-hand tutorial. Its images live in `docs/images/`.
- `adapters/eventbridge/` is a prototype streamview adapter in Node.js, written in the shape of the adapters that ship with streamview. `scripts/adapter.sh` runs it.
- `scripts/` holds everything that runs. `Taskfile.yml` wraps the scripts, and tools come from `mise.toml`.

## Rules for the scripts

- All AWS calls go through `scripts/env.sh`, which points the CLI at AWS Emulator
  (`https://127.0.0.1:9297`) unless `USE_REAL_AWS=1`. Source it; do not hard-code endpoints.
- `scripts/tap.sh` must only ever read the dedicated `streamview-tap` queue. It deletes what it
  reads, so pointing it at a real consumer's queue would steal messages.
- The emulator version is pinned in `scripts/emulator.sh`. Change it there and nowhere else.
- Check shell changes with `bash -n scripts/*.sh`. End to end: `task up`, `task setup`,
  `COUNT=5 task publish`, then `./scripts/tap.sh` should print CloudEvents.

## Rules for the words

- British English. No em-dashes. Example data is a night at a bar that pours Tiny Rebel beer, never alice and bob.
- The tutorial is a route through the vendors' docs, not a replacement for them. Every page ends
  with `## Sources and further reading`.
- A limit of a tool needs the command that showed it or a link to the vendor saying so.
- Screenshots are streamview's own dark page from a real run. Numbers in the prose match the capture beside them.
- Nothing personal: no real account IDs, emails, usernames or home paths. The emulator's
  account is `000000000000`; a real one is written `123456789012`.
