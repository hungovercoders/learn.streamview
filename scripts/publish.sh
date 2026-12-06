#!/usr/bin/env bash
# Publishes the orders of a made-up shop that sells Tiny Rebel beer by the case:
#   OrderPlaced -> PaymentTaken | PaymentFailed -> OrderShipped
# All events of one order share detail.orderId, so streamview can trace them.
# After DRIFT_AFTER orders (default 25), some OrderPlaced events send "total"
# as text instead of a number, so streamview flags them in amber.
# Set DRIFT=0 to turn that off.
# Set BUS_PER_DOMAIN=1 to send each event to the bus of its domain (orders, payments,
# shipping) and not to the one bus $BUS. The buses must exist: scripts/adapter.sh makes them.
#
#   ./scripts/publish.sh          # runs until Ctrl-C
#   COUNT=10 ./scripts/publish.sh # 10 orders, then stops
#   BUS_PER_DOMAIN=1 ./scripts/publish.sh
set -euo pipefail
. "$(dirname "$0")/env.sh"

COUNT="${COUNT:-0}"
DRIFT="${DRIFT:-1}"
DRIFT_AFTER="${DRIFT_AFTER:-25}"

# Clwb Tropica is in twice, so it outsells the rest.
BEERS=("Cwtch" "Stay Puft" "Clwb Tropica" "Clwb Tropica" "Easy Livin" "Hank" "Fubar" "Juicy" "Dutty")
# The price of a case of each beer above, in pence.
PRICES=(3600 4200 3800 3800 3400 3000 4800 3900 3700)

put() { # source detail-type detail-json
  local entries out failed bus="$BUS"
  if [ "${BUS_PER_DOMAIN:-0}" = "1" ]; then bus="${1##*.}"; fi   # com.hungovercoders.orders -> orders
  entries=$(jq -nc --arg bus "$bus" --arg src "$1" --arg dt "$2" --argjson d "$3" \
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
  drinker="drinker_$(printf '%05d' $((RANDOM % 2000)))"
  pick=$((RANDOM % ${#BEERS[@]}))
  beer="${BEERS[$pick]}"
  cases=$((RANDOM % 4 + 1))
  pence=$((PRICES[pick] * cases))
  total=$(printf '%d.%02d' $((pence / 100)) $((pence % 100)))

  if [ "$DRIFT" = "1" ] && [ "$n" -gt "$DRIFT_AFTER" ] && [ $((RANDOM % 6)) -eq 0 ]; then
    total_json="\"$total\""   # a "bad release": the number becomes text
  else
    total_json="$total"
  fi

  put com.hungovercoders.orders OrderPlaced \
    "{\"orderId\":\"$order\",\"customerId\":\"$drinker\",\"beer\":\"$beer\",\"cases\":$cases,\"total\":$total_json,\"currency\":\"GBP\"}"
  pause

  if [ $((RANDOM % 10)) -eq 0 ]; then
    put com.hungovercoders.payments PaymentFailed \
      "{\"orderId\":\"$order\",\"reason\":\"card_declined\",\"amount\":$total}"
    log "order $n $order: $cases x $beer, payment failed"
  else
    put com.hungovercoders.payments PaymentTaken \
      "{\"orderId\":\"$order\",\"amount\":$total,\"method\":\"card\"}"
    pause
    put com.hungovercoders.shipping OrderShipped \
      "{\"orderId\":\"$order\",\"beer\":\"$beer\",\"cases\":$cases,\"carrier\":\"royal-mail\",\"trackingId\":\"RM$RANDOM$RANDOM\"}"
    log "order $n $order: $cases x $beer, shipped"
  fi
  pause
done
