#!/usr/bin/env bash
# Creates the event bus, a dedicated tap queue, and a catch-all rule that
# copies every event on the bus into the tap queue for streamview.
# Safe to run more than once.
set -euo pipefail
. "$(dirname "$0")/env.sh"

if aws events describe-event-bus --name "$BUS" >/dev/null 2>&1; then
  log "bus $BUS already exists"
else
  aws events create-event-bus --name "$BUS" >/dev/null
  log "created bus $BUS"
fi

QURL=$(aws sqs create-queue --queue-name "$TAP_QUEUE" \
  --attributes MessageRetentionPeriod=3600 --query QueueUrl --output text)
QARN=$(aws sqs get-queue-attributes --queue-url "$QURL" \
  --attribute-names QueueArn --query Attributes.QueueArn --output text)
log "tap queue $QARN"

# Matches every event your account puts on the bus. An exact account match,
# because AWS Emulator never delivers for an empty {"prefix": ""} pattern.
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
RULE_ARN=$(aws events put-rule --name "$TAP_RULE" --event-bus-name "$BUS" \
  --event-pattern "{\"account\":[\"$ACCOUNT\"]}" --query RuleArn --output text)
log "rule $RULE_ARN"

# Lets EventBridge write to the queue. Needed on real AWS and on AWS Emulator.
POLICY=$(jq -nc --arg q "$QARN" --arg r "$RULE_ARN" '{
  Version: "2012-10-17",
  Statement: [{
    Effect: "Allow",
    Principal: { Service: "events.amazonaws.com" },
    Action: "sqs:SendMessage",
    Resource: $q,
    Condition: { ArnEquals: { "aws:SourceArn": $r } }
  }]
}')
aws sqs set-queue-attributes --queue-url "$QURL" \
  --attributes "$(jq -nc --arg p "$POLICY" '{Policy: $p}')"

aws events put-targets --rule "$TAP_RULE" --event-bus-name "$BUS" \
  --targets "Id=streamview-tap,Arn=$QARN" >/dev/null
log "done: every event on $BUS is copied to $TAP_QUEUE"
