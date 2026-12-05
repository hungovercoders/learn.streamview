#!/usr/bin/env bash
# Publishes a mock order flow to the bus:
#   OrderPlaced -> PaymentTaken | PaymentFailed -> OrderShipped
# All events of one order share detail.orderId, so streamview can trace them.
# After DRIFT_AFTER orders (default 25), some OrderPlaced events send "total"
# as text instead of a number, so streamview flags them in amber.
# Set DRIFT=0 to turn that off.
#
#   ./scripts/publish.sh          # runs until Ctrl-C
#   COUNT=10 ./scripts/publish.sh # 10 orders, then stops
set -euo pipefail
. "$(dirname "$0")/env.sh"

COUNT="${COUNT:-0}"
DRIFT="${DRIFT:-1}"
DRIFT_AFTER="${DRIFT_AFTER:-25}"

put() { # source detail-type detail-json
  local entries out failed
  entries=$(jq -nc --arg bus "$BUS" --arg src "$1" --arg dt "$2" --argjson d "$3" \
    '[{EventBusName: $bus, Source: $src, DetailType: $dt, Detail: ($d | tojson)}]')
  out=$(aws events put-events --entries "$entries" --output json)
  failed=$(jq -r '.FailedEntryCount // 0' <<<"$out")
  if [ "$failed" != "0" ]; then log "put-events failed: $out"; fi
}

pause() { sleep "0.$((RANDOM % 9 + 1))"; }

n=0
while [ "$COUNT" = "0" ] || [ "$n" -lt "$COUNT" ]; do
  n=$((n + 1))
  order="ord_$(printf '%05d' "$n")_$RANDOM"
  customer="cus_$((RANDOM % 50 + 1))"
  pence=$((RANDOM % 20000 + 500))
  total=$(printf '%d.%02d' $((pence / 100)) $((pence % 100)))

  if [ "$DRIFT" = "1" ] && [ "$n" -gt "$DRIFT_AFTER" ] && [ $((RANDOM % 6)) -eq 0 ]; then
    total_json="\"$total\""   # a "bad release": the number becomes text
  else
    total_json="$total"
  fi

  put com.hungovercoders.orders OrderPlaced \
    "{\"orderId\":\"$order\",\"customerId\":\"$customer\",\"total\":$total_json,\"currency\":\"GBP\",\"items\":$((RANDOM % 4 + 1))}"
  pause

  if [ $((RANDOM % 10)) -eq 0 ]; then
    put com.hungovercoders.payments PaymentFailed \
      "{\"orderId\":\"$order\",\"reason\":\"card_declined\",\"amount\":$total}"
    log "order $n $order: payment failed"
  else
    put com.hungovercoders.payments PaymentTaken \
      "{\"orderId\":\"$order\",\"amount\":$total,\"provider\":\"stripe\"}"
    pause
    put com.hungovercoders.shipping OrderShipped \
      "{\"orderId\":\"$order\",\"carrier\":\"royal-mail\",\"trackingId\":\"RM$RANDOM$RANDOM\"}"
    log "order $n $order: shipped"
  fi
  pause
done
