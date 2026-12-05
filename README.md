# learn.streamview

Watch **Amazon EventBridge** events go by, live, on one timeline. No AWS account needed.

This repo connects three new tools:

- **[AWS Emulator](https://docs.aws.amazon.com/emulator/latest/userguide/)**: AWS's own local emulator of the AWS APIs
- **Amazon EventBridge** (in the emulator): a custom bus with a catch-all rule
- **[streamview](https://www.eventcatalog.dev/tools/streamview)** by EventCatalog: anything that emits JSON, on one live timeline in your browser

<p align="center">
  <img src="docs/images/demo.gif" alt="streamview filling with live EventBridge events from AWS Emulator: one lane per detail-type, failed payments in red, a drifted OrderPlaced event in amber, then a click on it shows the trace of that order across three lanes" width="100%">
</p>

In about 20 seconds the recording above shows:

- **One lane per `detail-type`.** `OrderPlaced`, `PaymentTaken`, `PaymentFailed` and `OrderShipped` fill up as orders flow.
- **Failures in red.** streamview colours a lane named like "failed" without any setup.
- **Shape drift in amber.** A "bad release" starts sending `total` as text instead of a number. streamview learned the usual shape from the first 20 events and flags the change.
- **One order, traced.** Click an event and streamview joins every event with the same `orderId` across the lanes, with the time between each step.

---

## Quick start

You need **Docker**, plus `aws`, `jq` and `task` (`mise install` gives you all three), and streamview:

```bash
curl -fsSL https://github.com/event-catalog/streamview/releases/latest/download/install.sh | sh
```

Then:

```bash
git clone https://github.com/hungovercoders/learn.streamview.git
cd learn.streamview

task            # builds + starts AWS Emulator, creates the bus and tap, opens streamview
```

In a second terminal:

```bash
task publish    # mock orders until Ctrl-C  (COUNT=20 task publish for 20)
```

Open <http://localhost:4747> if your browser didn't open by itself. No streamview install? Use `task view:docker` in place of `task view`.

---

## How it works

streamview reads Kafka, NATS, RabbitMQ, webhooks, and any command that prints JSON. It has no EventBridge adapter, so this repo adds a **tap**:

```mermaid
flowchart LR
    P["publish.sh<br/>mock orders"] -- PutEvents --> B[("orders-bus<br/>EventBridge")]
    B -- your rules --> C["your real consumers"]
    B -- "catch-all rule" --> Q[["streamview-tap<br/>SQS queue"]]
    Q -- "tap.sh<br/>EventBridge → CloudEvent" --> S["streamview serve -"]
    S --> W(["browser<br/>localhost:4747"])
```

1. A catch-all rule on the bus copies **every** event into `streamview-tap`, a queue that exists only for streamview.
2. `tap.sh` long-polls that queue, turns each EventBridge envelope into a [CloudEvent](https://www.eventcatalog.dev/tools/streamview/docs/reference/event-format), and prints one per line.
3. `streamview serve -` reads them from stdin.

Your real consumers keep their own queues, so the tap takes nothing from them. Never point `tap.sh` at a consumer's queue: reading an SQS message hides it from everyone else.

### The mapping

| streamview (CloudEvent) | from EventBridge |
|---|---|
| `type`: the lane | `detail-type` |
| `id`, `source`, `time` | `id`, `source`, `time` |
| `correlationid`: the trace | `detail.orderId`, or else `detail.correlationId` |
| `data`: filters and drift checks | `detail` |
| `broker`, `channel` | `eventbridge` (gives the lane the EventBridge icon), the bus name |

To trace your own events, change the `correlationid` line in [`scripts/tap.sh`](scripts/tap.sh) to the field they share.

---

## Repo layout

```
learn.streamview/
├── Taskfile.yml          # task up | setup | view | view:docker | publish | down
├── compose.yaml          # AWS Emulator on https://127.0.0.1:9297
├── Dockerfile            # builds the emulator image from AWS's LTS package
├── mise.toml             # aws-cli, jq, task
└── scripts/
    ├── env.sh            # points the AWS CLI at the emulator (or real AWS)
    ├── setup.sh          # bus + tap queue + queue policy + catch-all rule
    ├── publish.sh        # mock order flow, with failures and drift
    └── tap.sh            # SQS tap → CloudEvents on stdout
```

### Knobs

| Variable | Default | What it does |
|---|---|---|
| `BUS` | `orders-bus` | The event bus to create and tap |
| `COUNT` | `0` (forever) | Orders for `publish.sh` to send |
| `DRIFT` / `DRIFT_AFTER` | `1` / `25` | Turn the "bad release" on or off, and after how many orders it starts |
| `USE_REAL_AWS` | `0` | `1` uses your normal AWS profile instead of the emulator |
| `EMULATOR_URL` | `https://127.0.0.1:9297` | Point at a different emulator |

---

## Things we learned about AWS Emulator

AWS Emulator came out in November 2026. These are the points that mattered here:

- **On a Mac it runs in Docker.** It runs natively only on Linux, and AWS publishes no image, so `task up` builds one from the LTS RPM. It picks `aarch64` or `x86_64` for you.
- **HTTPS only, with its own keys.** At start it writes `emulator_credentials`, `config` and `ca.pem` to `~/.aws/emulator/9297/`. `scripts/env.sh` loads them for you.
- **Don't use `{"prefix": ""}` as a catch-all.** Empty-string patterns never deliver in the emulator ([open issue](https://github.com/aws/aws-emulator/tree/main/issues/things-that-do-not-work)), so the rule matches on your account ID instead.
- **The queue policy matters.** The emulator checks that EventBridge may send to the queue, as AWS does.
- **CloudWatch Logs is not a good tap.** `FilterLogEvents` is still a stub in the emulator, which is one reason this repo taps through SQS.
- **State is in memory.** `task down` loses the bus and queue. Run `task setup` again after `task up`.
- **AWS CLI v1 ignores `AWS_ENDPOINT_URL` for SQS**, so the scripts pass `--endpoint-url` themselves.

On Linux you can skip Docker: install the RPM, run `aws-emulator`, then `task setup` and `task view` as usual.

---

## Try it against real AWS

The same scripts work on a real bus with your normal AWS profile. `setup.sh` adds one rule and one queue:

```bash
USE_REAL_AWS=1 BUS=my-bus ./scripts/setup.sh
USE_REAL_AWS=1 BUS=my-bus ./scripts/tap.sh | streamview serve - --open
```

---

## Links

- streamview: <https://www.eventcatalog.dev/tools/streamview> · [docs](https://www.eventcatalog.dev/tools/streamview/docs) · [GitHub](https://github.com/event-catalog/streamview)
- AWS Emulator: [user guide](https://docs.aws.amazon.com/emulator/latest/userguide/) · [GitHub](https://github.com/aws/aws-emulator)
- EventCatalog: <https://www.eventcatalog.dev>
- Hungovercoders: <https://hungovercoders.com>
