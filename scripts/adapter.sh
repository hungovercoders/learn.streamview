#!/usr/bin/env bash
# Runs the prototype EventBridge adapter in adapters/eventbridge and prints one
# CloudEvent per line, ready to pipe into `streamview serve -`.
#
# It does what setup.sh and tap.sh do together, in one program: it makes a rule
# and a queue of its own on the bus, reads the queue, and removes both when it stops.
# Extra arguments go to the adapter (try --help).
#
#   ./scripts/adapter.sh | streamview serve - --open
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
  # The adapter reads a bus and does not make one. On the emulator, make it here.
  aws events describe-event-bus --name "$BUS" >/dev/null 2>&1 || aws events create-event-bus --name "$BUS" >/dev/null
fi

exec node adapters/eventbridge/index.mjs --bus "$BUS" --correlation-field orderId \
  ${emulator[@]+"${emulator[@]}"} "$@"
