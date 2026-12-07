#!/usr/bin/env bash
# Publishes a night at a made-up bar that pours Tiny Rebel beer:
#   BeerBought | CardDeclined -> BeerPoured -> BeerDrunk | BeerSpilled
# All events of one round share detail.roundId, so streamview can trace them.
# After DRIFT_AFTER rounds (default 25), some BeerBought events send "price"
# as text instead of a number, so streamview flags them in amber.
# Set DRIFT=0 to turn that off.
# Set BUS_PER_DOMAIN=1 to send each event to the bus of its domain (till, bar,
# tables) and not to the one bus $BUS. The buses must exist: scripts/adapter.sh makes them.
#
#   ./scripts/publish.sh          # runs until Ctrl-C
#   COUNT=10 ./scripts/publish.sh # 10 rounds, then stops
#   BUS_PER_DOMAIN=1 ./scripts/publish.sh
set -euo pipefail
. "$(dirname "$0")/env.sh"

COUNT="${COUNT:-0}"
DRIFT="${DRIFT:-1}"
DRIFT_AFTER="${DRIFT_AFTER:-25}"

# Clwb Tropica is in twice, so it outsells the rest.
BEERS=("Cwtch" "Stay Puft" "Clwb Tropica" "Clwb Tropica" "Easy Livin" "Hank" "Fubar" "Juicy" "Dutty")
# The made-up price of a pint of each beer above, in pence.
PRICES=(520 610 560 560 500 480 690 570 550)
SPILLS=("elbow" "dancing" "dog" "handshake" "dartboard")

put() { # source detail-type detail-json
  local entries out failed bus="$BUS"
  if [ "${BUS_PER_DOMAIN:-0}" = "1" ]; then bus="${1##*.}"; fi   # com.hungovercoders.till -> till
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
  round="rnd_$(printf '%05d' "$n")_$RANDOM"
  drinker="drinker_$(printf '%05d' $((RANDOM % 2000)))"
  pick=$((RANDOM % ${#BEERS[@]}))
  beer="${BEERS[$pick]}"
  pints=$((RANDOM % 4 + 1))
  pence=$((PRICES[pick] * pints))
  price=$(printf '%d.%02d' $((pence / 100)) $((pence % 100)))
  table=$((RANDOM % 12 + 1))

  if [ $((RANDOM % 10)) -eq 0 ]; then
    put com.hungovercoders.till CardDeclined \
      "{\"roundId\":\"$round\",\"drinkerId\":\"$drinker\",\"reason\":\"card_declined\",\"amount\":$price}"
    log "round $n $round: $pints x $beer, card declined"
    pause
    continue
  fi

  if [ "$DRIFT" = "1" ] && [ "$n" -gt "$DRIFT_AFTER" ] && [ $((RANDOM % 6)) -eq 0 ]; then
    price_json="\"$price\""   # a "bad release" of the till: the number becomes text
  else
    price_json="$price"
  fi

  put com.hungovercoders.till BeerBought \
    "{\"roundId\":\"$round\",\"drinkerId\":\"$drinker\",\"beer\":\"$beer\",\"pints\":$pints,\"price\":$price_json,\"currency\":\"GBP\"}"
  pause
  put com.hungovercoders.bar BeerPoured \
    "{\"roundId\":\"$round\",\"beer\":\"$beer\",\"pints\":$pints,\"tap\":$((pick + 1))}"
  pause

  if [ $((RANDOM % 10)) -eq 0 ]; then
    put com.hungovercoders.tables BeerSpilled \
      "{\"roundId\":\"$round\",\"beer\":\"$beer\",\"pints\":1,\"table\":$table,\"cause\":\"${SPILLS[$((RANDOM % ${#SPILLS[@]}))]}\"}"
    log "round $n $round: $pints x $beer, spilled"
  else
    put com.hungovercoders.tables BeerDrunk \
      "{\"roundId\":\"$round\",\"beer\":\"$beer\",\"pints\":$pints,\"table\":$table}"
    log "round $n $round: $pints x $beer, drunk"
  fi
  pause
done
