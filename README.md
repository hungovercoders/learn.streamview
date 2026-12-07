# learn.streamview

The code behind a [hungovercoders](https://hungovercoders.com) tutorial on watching **Amazon EventBridge** events live in **[streamview](https://www.eventcatalog.dev/tools/streamview)**, the event timeline from the [EventCatalog](https://www.eventcatalog.dev) team. A made-up bar pours Tiny Rebel beer, every pint bought, poured, drunk or spilled goes onto an event bus, and streamview shows each one as it happens. It all runs on [AWS Emulator](https://github.com/aws/aws-emulator), so no AWS account is needed.

![The streamview page filling with live events from an EventBridge bus on AWS Emulator. Five lanes, BeerBought, BeerPoured, BeerDrunk, BeerSpilled and CardDeclined, gain a bar for each event. Declined cards are red and one BeerBought event with a changed shape is amber](docs/images/bar-night-live.gif)

## The tutorial

| Where | What it is |
| --- | --- |
| [The blog post](https://hungovercoders.com/blog/2026-12-05-live-eventbridge-events-with-streamview-and-aws-emulator) | The short version, with the answer to "can streamview do serverless?" |
| [`docs/1.eventbridge_streamview.md`](./docs/1.eventbridge_streamview.md) | The longer, do-it-by-hand version, one AWS command at a time |

## What is in here

```txt
scripts/        the emulator, the bus and tap, the publisher that plays the bar and the tap itself
adapters/       a prototype EventBridge adapter for streamview, in Node.js
docs/           the tutorial and its images
Taskfile.yml    task up | setup | view | view:docker | publish | down
mise.toml       aws-cli, jq and task for anyone using mise
```

## You will need

- [streamview](https://www.eventcatalog.dev/tools/streamview/docs/how-to/install-streamview), or Docker to run its image
- The [AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html), [jq](https://jqlang.org) and [task](https://taskfile.dev). `mise install` gets all three
- For AWS Emulator: on Linux and WSL the script downloads it, which needs curl, gpg, gpgv and dpkg-deb (a Debian or Ubuntu has them). Without those, and on macOS, it needs Docker. On Windows, use WSL

## Run it

```bash
curl -fsSL https://github.com/event-catalog/streamview/releases/latest/download/install.sh | sh

git clone https://github.com/hungovercoders/learn.streamview.git
cd learn.streamview

task            # starts AWS Emulator, creates the bus and the tap, opens streamview
```

In a second terminal:

```bash
task publish    # rounds of beer until Ctrl-C  (COUNT=20 task publish for 20)
```

Open <http://localhost:4747> if the browser did not open by itself. Without streamview installed, use `task view:docker` in place of `task view`. When you are done, `task down` stops the emulator.

## How it works

streamview [has no EventBridge adapter](https://www.eventcatalog.dev/tools/streamview/docs/reference/limits), so the repo adds a tap. A catch-all rule copies every event on the bus into a queue that exists only for streamview, and `scripts/tap.sh` turns each one into a [CloudEvent](https://www.eventcatalog.dev/tools/streamview/docs/reference/event-format) for `streamview serve -` to read.

![A publisher script sends rounds of beer to the taproom EventBridge bus. The bus delivers to your real consumers through their own rules, and a catch-all rule copies every event to an SQS queue called streamview-tap. The tap.sh script turns each event into a CloudEvent and streamview shows them in the browser, one lane per detail-type](docs/images/eventbridge-tap.svg)

Your real consumers keep their own queues, so the tap takes nothing from them. Never point `tap.sh` at a consumer's queue: it deletes what it reads.

## The adapter prototype

`adapters/eventbridge/index.mjs` does what `setup.sh` and `tap.sh` do together, in one Node.js program written in the shape of the [adapters that ship with streamview](https://github.com/event-catalog/streamview/tree/main/adapters). It makes a rule and a queue of its own on the bus, prints each event as a CloudEvent, and removes both when it stops.

```bash
task up
task view:adapter     # in place of task setup and task view
```

With a bus per domain, name them all and each becomes a channel of its own on the one page: `BUS=till,bar,tables task view:adapter`.

It is a prototype and has only run against AWS Emulator. The [tutorial](./docs/1.eventbridge_streamview.md#the-adapter-prototype) has the detail.

## Settings

| Variable | What it does |
| --- | --- |
| `BUS` | The event bus to create and tap. Default `taproom` |
| `COUNT` | Rounds for `publish.sh` to send. Default `0`, which means until Ctrl-C |
| `DRIFT`, `DRIFT_AFTER` | Turn the "bad release" on or off, and after how many rounds it starts. Defaults `1` and `25` |
| `USE_REAL_AWS` | `1` uses your normal AWS profile in place of the emulator |
| `EMULATOR_VERSION` | The AWS Emulator version to run. Pinned in `scripts/emulator.sh` |

Both tools send anonymous usage data unless told not to. `streamview telemetry off` and `EMULATOR_TELEMETRY=off` turn it off.

## Licence

MIT. See [LICENSE](./LICENSE).
