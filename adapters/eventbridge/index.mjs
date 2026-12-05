#!/usr/bin/env node
// streamview-source-eventbridge: reads Amazon EventBridge buses and prints every event as
// a CloudEvent, one JSON object per line, for `streamview serve -`.
//
//   node index.mjs --bus beer-shop --correlation-field orderId | streamview serve -
//   node index.mjs --bus orders,payments,shipping --correlation-field orderId | streamview serve -
//
// A prototype, written in the shape of the adapters that ship with streamview.
//
// It only listens. A bus keeps no log to read, and an SQS message is gone once a consumer
// of its queue takes it, so this program never reads a queue that belongs to your
// services. For each bus it makes a queue of its own instead, and a rule on the bus that
// sends a copy of every event to that queue. Your own rules and their targets are not touched.
//
// When this program stops it removes its rules and queues. If it is killed before it
// can, they stay: the queue keeps messages for one hour only, and
// `node index.mjs --bus NAME --cleanup` removes what earlier runs left.
//
// The price is that there is no history: you see events from the moment this starts.
//
// An event whose detail already is a CloudEvent is passed through. Anything else is
// wrapped: the detail-type becomes its type, and the detail becomes its data.
import { EventBridgeClient, DescribeEventBusCommand, PutRuleCommand, PutTargetsCommand, RemoveTargetsCommand, DeleteRuleCommand, ListRulesCommand } from '@aws-sdk/client-eventbridge';
import { SQSClient, CreateQueueCommand, GetQueueAttributesCommand, SetQueueAttributesCommand, ReceiveMessageCommand, DeleteMessageBatchCommand, DeleteQueueCommand, GetQueueUrlCommand } from '@aws-sdk/client-sqs';
import { randomBytes } from 'node:crypto';

const args = process.argv.slice(2);
const flag = (name, fallback) => { const at = args.indexOf(name); return at >= 0 && args[at + 1] ? args[at + 1] : fallback; };
if (args.includes('--help')) {
  console.error(`streamview-source-eventbridge

  --bus NAME[,..]               the event buses to read; default: default. Each bus is
                                a channel of its own on the page
  --region NAME                 the AWS Region; default: that of your AWS configuration
  --endpoint URL                send the AWS calls to this address, for an emulator.
                                AWS_ENDPOINT_URL does the same
  --pattern JSON                the event pattern of the rule; default: every event,
                                {"source":[{"prefix":""}]}
  --correlation-field NAME[,..] for events that are not CloudEvents: the field of the
                                detail that identifies what they belong to, such as
                                orderId. Use a period to go into an object
  --type-prefix TEXT            put before the detail-type to make the type of wrapped events
  --cleanup                     remove the rules and queues that earlier runs left on
                                these buses, and stop

  Credentials come from the usual places of the AWS SDK: the environment, a profile
  (AWS_PROFILE), or the role of the computer.`);
  process.exit(0);
}

const buses = [...new Set(flag('--bus', 'default').split(',').map((item) => item.trim()).filter(Boolean))];
const region = flag('--region', undefined);
const endpoint = flag('--endpoint', undefined);
const pattern = flag('--pattern', '{"source":[{"prefix":""}]}');
const correlationFields = (flag('--correlation-field', '') || '').split(',').map((item) => item.trim()).filter(Boolean);
const typePrefix = flag('--type-prefix', '');
const PREFIX = 'streamview-tap-';                       // of every rule and queue we make
// One for each bus: the name of this run's rule and queue there, and what is made so far.
const taps = buses.map((bus) => ({ bus, name: PREFIX + randomBytes(4).toString('hex'), queueUrl: null, ruleMade: false }));
const note = (...parts) => console.error('[eventbridge]', ...parts);   // stdout is for events only
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

try { JSON.parse(pattern); } catch { note('--pattern is not JSON:', pattern); process.exit(2); }

const settings = { ...(region ? { region } : {}), ...(endpoint ? { endpoint } : {}) };
const events = new EventBridgeClient(settings);
const sqs = new SQSClient(settings);

// ---- events to CloudEvents --------------------------------------------------------------
const at = (value, path) => path.split('.').reduce((inner, key) => (inner && typeof inner === 'object' ? inner[key] : undefined), value);

// One hint, for the most common reason that the page shows no orders.
let wrapped = 0, correlated = false;
const HINT_AFTER = 200;
function countWrapped(hasCorrelation) {
  if (hasCorrelation) correlated = true;
  if (++wrapped !== HINT_AFTER || correlated) return;
  note('none of the first ' + HINT_AFTER + ' events has a correlation ID, so the page cannot group them into orders.'
    + (correlationFields.length ? ' --correlation-field ' + correlationFields.join(',') + ' is set, but no event has that field in its detail.' : '')
    + ' Use --correlation-field NAME to name the field of the detail that related events share (such as orderId).');
}

// `envelope` is the event as EventBridge delivers it. `sent` is the time, in milliseconds,
// at which EventBridge put it in our queue. `bus` is the bus it came from.
function toCloudEvent(envelope, sent, bus) {
  const detail = envelope.detail;

  // The detail is the whole CloudEvent.
  if (detail && typeof detail === 'object' && detail.specversion && detail.id && detail.source && detail.type) {
    return { broker: 'eventbridge', channel: bus, ...detail };
  }

  let given;
  for (const field of correlationFields) {
    const value = at(detail, field);
    if (typeof value === 'string' || typeof value === 'number') { given = value; break; }
  }
  countWrapped(given !== undefined);
  // The time of the envelope is in whole seconds. EventBridge puts an event in our queue
  // a moment after it is published, so that moment is the better time when the two agree:
  // with whole seconds, all events of one second would be drawn on top of each other.
  const stated = Date.parse(envelope.time);
  const time = new Date(sent > 0 && !(Math.abs(sent - stated) > 2000) ? sent : stated || Date.now());
  return {
    specversion: '1.0',
    id: String(envelope.id),
    source: String(envelope.source),
    type: typePrefix + envelope['detail-type'],
    time: time.toISOString(),
    broker: 'eventbridge',
    channel: bus,
    ...(given !== undefined ? { correlationid: String(given) } : {}),
    ...(Array.isArray(envelope.resources) && envelope.resources.length ? { resources: envelope.resources } : {}),
    datacontenttype: 'application/json',
    data: detail,
  };
}

async function write(text) {
  // If the reader is slow, wait for it rather than buffering without limit.
  if (!process.stdout.write(text)) await new Promise((resolve) => process.stdout.once('drain', resolve));
}

// ---- our rule and our queue -------------------------------------------------------------
let stopping = false;
const waiting = new AbortController();      // ends the long poll when we stop

async function remove(bus, rule, url) {
  if (rule) {
    await events.send(new RemoveTargetsCommand({ Rule: rule, EventBusName: bus, Ids: ['streamview'] })).catch(() => {});
    await events.send(new DeleteRuleCommand({ Name: rule, EventBusName: bus })).catch((error) => note('cannot delete the rule', rule + ':', error.message));
  }
  if (url) await sqs.send(new DeleteQueueCommand({ QueueUrl: url })).catch((error) => note('cannot delete the queue:', error.message));
}

// Removes what this run made for one bus, whole or half made.
async function clear(tap) {
  await remove(tap.bus, tap.ruleMade ? tap.name : null, tap.queueUrl);
  tap.ruleMade = false; tap.queueUrl = null;
}

async function stop() {
  if (stopping) return;
  stopping = true;
  waiting.abort();
  await Promise.race([Promise.all(taps.map(clear)), sleep(8000)]);
  note('removed the rule and the queue', taps.map((tap) => tap.name).join(', '));
  process.exit(0);
}
process.on('SIGINT', stop);
process.on('SIGTERM', stop);
process.stdout.on('error', stop);   // the reader went away
// When streamview starts this program it holds our standard input open, and never writes
// to it. Its end means that streamview is gone, however that happened.
if (process.env.STREAMVIEW_CHILD) { process.stdin.on('end', stop).on('error', stop).resume(); }

// What earlier runs left behind, if they were killed before they could remove it.
async function cleanup(bus) {
  let found = 0, token;
  do {
    const page = await events.send(new ListRulesCommand({ EventBusName: bus, NamePrefix: PREFIX, NextToken: token }));
    for (const rule of page.Rules || []) {
      const url = await sqs.send(new GetQueueUrlCommand({ QueueName: rule.Name })).then((answer) => answer.QueueUrl, () => null);
      await remove(bus, rule.Name, url);
      note('removed', rule.Name);
      found++;
    }
    token = page.NextToken;
  } while (token);
  note(found ? 'removed ' + found + ' left by earlier runs' : 'nothing to remove on the bus ' + bus);
}

async function listen(tap) {
  const { bus, name } = tap;
  await events.send(new DescribeEventBusCommand({ Name: bus }));     // fails if there is no such bus

  // Our own queue. One hour of retention: if we are killed and cannot delete it, it does
  // not fill up for ever. It has no effect on the queues of your services.
  const queueUrl = tap.queueUrl = (await sqs.send(new CreateQueueCommand({ QueueName: name, Attributes: { MessageRetentionPeriod: '3600' }, tags: { 'made-by': 'streamview' } }))).QueueUrl;
  const queueArn = (await sqs.send(new GetQueueAttributesCommand({ QueueUrl: queueUrl, AttributeNames: ['QueueArn'] }))).Attributes.QueueArn;

  const ruleArn = (await events.send(new PutRuleCommand({ Name: name, EventBusName: bus, EventPattern: pattern, Description: 'A copy of the events of this bus for streamview. Safe to delete.' }))).RuleArn;
  tap.ruleMade = true;
  // Only this one rule may write to the queue.
  const policy = { Version: '2012-10-17', Statement: [{ Effect: 'Allow', Principal: { Service: 'events.amazonaws.com' }, Action: 'sqs:SendMessage', Resource: queueArn, Condition: { ArnEquals: { 'aws:SourceArn': ruleArn } } }] };
  await sqs.send(new SetQueueAttributesCommand({ QueueUrl: queueUrl, Attributes: { Policy: JSON.stringify(policy) } }));
  const target = await events.send(new PutTargetsCommand({ Rule: name, EventBusName: bus, Targets: [{ Id: 'streamview', Arn: queueArn }] }));
  if (target.FailedEntryCount) throw new Error('EventBridge did not accept the queue as a target: ' + JSON.stringify(target.FailedEntries));
  note('reading the bus', bus, 'through the rule and the queue', name);

  // Events are printed in the order they came, and deleted from our queue when printed.
  for (;;) {
    const batch = await sqs.send(new ReceiveMessageCommand({ QueueUrl: queueUrl, MaxNumberOfMessages: 10, WaitTimeSeconds: 10, MessageSystemAttributeNames: ['SentTimestamp'], AttributeNames: ['SentTimestamp'] }), { abortSignal: waiting.signal });
    const messages = batch.Messages || [];
    if (!messages.length) continue;
    // One batch can hold events out of sequence.
    messages.sort((a, b) => Number(a.Attributes?.SentTimestamp || 0) - Number(b.Attributes?.SentTimestamp || 0));
    let lines = '';
    for (const message of messages) {
      let envelope;
      try { envelope = JSON.parse(message.Body); } catch { continue; }
      if (!envelope || typeof envelope !== 'object' || !envelope['detail-type']) continue;
      lines += JSON.stringify(toCloudEvent(envelope, Number(message.Attributes?.SentTimestamp || 0), bus)) + '\n';
    }
    await write(lines);
    await sqs.send(new DeleteMessageBatchCommand({ QueueUrl: queueUrl, Entries: messages.map((message, index) => ({ Id: String(index), ReceiptHandle: message.ReceiptHandle })) }));
  }
}

if (args.includes('--cleanup')) {
  try { for (const bus of buses) await cleanup(bus); process.exit(0); } catch (error) { note('cannot clean up:', error.message); process.exit(1); }
}

// Keep trying: the network may drop, and an emulator may start after we do.
async function follow(tap) {
  let failures = 0;
  while (!stopping) {
    try {
      await listen(tap);
    } catch (error) {
      if (stopping) break;
      if (error.name === 'ResourceNotFoundException' && !tap.ruleMade) { note('there is no event bus', tap.bus); await Promise.all(taps.map(clear)); process.exit(2); }
      if (/AccessDenied|not authorized|UnrecognizedClient|InvalidClientTokenId|CredentialsProviderError/i.test(error.name + ' ' + error.message)) {
        note('AWS refused:', error.message);
        await Promise.all(taps.map(clear));
        process.exit(2);
      }
      if (failures++ % 15 === 0) note('cannot read the bus', tap.bus + ':', error.message, '· trying again');
      await clear(tap);   // start clean: the rule and queue of this run may be half made
    }
    if (stopping) break;
    await sleep(2000);
  }
}
await Promise.all(taps.map(follow));
