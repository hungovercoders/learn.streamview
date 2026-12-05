#!/usr/bin/env bash
# Runs the prototype EventBridge adapter in adapters/eventbridge and prints one
# CloudEvent per line, ready to pipe into `streamview serve -`.
#
# It does what setup.sh and tap.sh do together, in one program: it makes a rule
# and a queue of its own on the bus, reads the queue, and removes both when it stops.
# Extra arguments go to the adapter (try --help).
# BUS can name more than one bus, with commas: each becomes a channel of its own.
#
#   ./scripts/adapter.sh | streamview serve - --open
#   BUS=orders,payments,shipping ./scripts/adapter.sh | streamview serve - --open
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/env.sh

if [ ! -d adapters/eventbridge/node_modules ]; then
  log "installing the adapter's packages"
  npm ci --prefix adapters/eventbridge --omit=dev --no-audit --no-fund --loglevel=error >&2
fi

emulator=()
if [ "${USE_REAL_AWS:-0}" != "1" ]; then
  emulator=(--endpoint "$EMULATOR_URL")
  # Node needs to be told to trust the emulator's own certificate.
  if [ -n "${AWS_CA_BUNDLE:-}" ]; then export NODE_EXTRA_CA_CERTS="$AWS_CA_BUNDLE"; fi
  # The adapter reads buses and does not make them. On the emulator, make them here.
  IFS=, read -r -a names <<<"$BUS"
  for name in "${names[@]}"; do
    aws events describe-event-bus --name "$name" >/dev/null 2>&1 || aws events create-event-bus --name "$name" >/dev/null
  done
fi

exec node adapters/eventbridge/index.mjs --bus "$BUS" --correlation-field orderId \
  ${emulator[@]+"${emulator[@]}"} "$@"
