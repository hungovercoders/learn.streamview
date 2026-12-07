#!/usr/bin/env bash
# Reads the dedicated tap queue and prints one CloudEvent per line,
# ready to pipe into `streamview serve -`.
#
# This queue exists only for streamview, so deleting what we read takes
# nothing away from your real consumers. Never point this at a consumer's queue.
#
#   ./scripts/tap.sh | streamview serve - --open
set -euo pipefail
. "$(dirname "$0")/env.sh"

QURL=$(tap_queue_url)
log "tapping $QURL (bus $BUS)"

# EventBridge envelope -> CloudEvent that streamview understands.
# broker "eventbridge" gives the lane the EventBridge icon,
# detail.roundId (or detail.correlationId) joins one round across lanes.
TO_CLOUDEVENT='
  .Messages[]?.Body | fromjson | {
    specversion: "1.0",
    id: .id,
    source: .source,
    type: .["detail-type"],
    time: .time,
    broker: "eventbridge",
    channel: $bus,
    correlationid: (.detail.roundId // .detail.correlationId // null),
    data: .detail
  } | with_entries(select(.value != null))'

while true; do
  if ! resp=$(aws sqs receive-message --queue-url "$QURL" \
      --max-number-of-messages 10 --wait-time-seconds 10 --output json 2>/dev/null); then
    log "receive failed, retrying"; sleep 2; continue
  fi
  [ -z "$resp" ] && continue

  jq -c --arg bus "$BUS" "$TO_CLOUDEVENT" <<<"$resp"

  entries=$(jq -c '[.Messages[]? | {Id: .MessageId, ReceiptHandle: .ReceiptHandle}]' <<<"$resp")
  if [ "$entries" != "[]" ]; then
    aws sqs delete-message-batch --queue-url "$QURL" --entries "$entries" >/dev/null
  fi
done
