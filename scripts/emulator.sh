#!/usr/bin/env bash
# Start and stop AWS Emulator, the local stand-in for AWS.
#
#   scripts/emulator.sh up     start it in the background and wait until it answers
#   scripts/emulator.sh down   stop it; the bus and the queue go with it
#
# up uses an aws-emulator already on your PATH. Without one, on Linux and WSL it
# downloads the pinned version into .tools/ and checks AWS's signature; on macOS and
# Windows, where there is no native package, it runs the emulator in Docker.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/env.sh

# Pinned so everyone runs the same emulator. Versions:
# https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS/versions.json
EMULATOR_VERSION="${EMULATOR_VERSION:-1.0.1046}"
EMULATOR_BASE=https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS
# The AWS publishing key that signs the emulator packages (from its user guide).
EMULATOR_KEY=98BCF336A3BE53B734E967C52E5BF49BD940F624
EMULATOR_BIN=.tools/aws-emulator/opt/aws-emulator/bin/aws-emulator
PID_FILE=.tools/emulator.pid
LOG_FILE=.tools/emulator.log
CONTAINER=learn-streamview-emulator

answers() { aws sts get-caller-identity >/dev/null 2>&1; }

install() {
  local arch tmp package
  case "$(uname -m)" in
    x86_64) arch=amd64 ;;
    aarch64 | arm64) arch=arm64 ;;
    *) log "No AWS Emulator package for $(uname -m)"; exit 1 ;;
  esac
  if ! command -v dpkg-deb >/dev/null || ! command -v gpgv >/dev/null; then
    log "Installing needs dpkg-deb and gpgv. Otherwise install AWS Emulator yourself so aws-emulator is on your PATH."
    exit 1
  fi
  tmp="$(mktemp -d)"
  package="aws-emulator_${EMULATOR_VERSION}-1_${arch}.deb"
  log "Downloading AWS Emulator $EMULATOR_VERSION"
  curl -fsSLo "$tmp/emulator.deb" "$EMULATOR_BASE/$package"
  curl -fsSLo "$tmp/emulator.deb.sig" "$EMULATOR_BASE/$package.sig"
  curl -fsSLo "$tmp/key.asc" https://downloads.aws.com/keys/gpg/current.asc
  if ! gpg --show-keys --with-colons "$tmp/key.asc" 2>/dev/null | grep -q "^fpr:::::::::$EMULATOR_KEY:"; then
    log "The AWS publishing key does not have the expected fingerprint"; exit 1
  fi
  gpg --dearmor < "$tmp/key.asc" > "$tmp/key.gpg"
  # The signature must be good and made by that key, not by another the key file also holds.
  gpgv --status-fd 1 --keyring "$tmp/key.gpg" "$tmp/emulator.deb.sig" "$tmp/emulator.deb" > "$tmp/status" 2>/dev/null
  if ! grep -aEq "^\\[GNUPG:\\] VALIDSIG ($EMULATOR_KEY .*|.* $EMULATOR_KEY)\$" "$tmp/status"; then
    log "The package is not signed by the AWS publishing key"; exit 1
  fi
  rm -rf .tools/aws-emulator && mkdir -p .tools/aws-emulator
  dpkg-deb -x "$tmp/emulator.deb" .tools/aws-emulator
  rm -rf "$tmp"
}

background() { # runs the emulator binary given, and remembers its process ID
  mkdir -p .tools
  nohup "$1" -p "$EMULATOR_PORT" > "$LOG_FILE" 2>&1 &
  echo $! > "$PID_FILE"
}

up() {
  if answers; then log "AWS Emulator already answers on $EMULATOR_URL"; return; fi
  if command -v aws-emulator >/dev/null; then
    background aws-emulator
  elif [ "$(uname -s)" = "Linux" ]; then
    if ! "$EMULATOR_BIN" -v 2>/dev/null | grep -qx "Version: $EMULATOR_VERSION"; then install; fi
    background "$EMULATOR_BIN"
  else
    local arch
    case "$(uname -m)" in arm64 | aarch64) arch=aarch64 ;; *) arch=x86_64 ;; esac
    docker build -t aws-emulator \
      --build-arg "PACKAGE=aws-emulator-${EMULATOR_VERSION}-1-${arch}.rpm" \
      -f scripts/emulator.Dockerfile scripts
    # The emulator writes this run's credentials and certificate under HOME, so
    # the container shares that folder with the tools out here. The 2 GB limit is
    # the one its user guide sets; only this computer can connect.
    mkdir -p "$HOME/.aws/emulator"
    docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
    docker run -d --name "$CONTAINER" --memory=2g --memory-swap=2g \
      -p "127.0.0.1:$EMULATOR_PORT:$EMULATOR_PORT" \
      -e HOME="$HOME" -v "$HOME/.aws/emulator:$HOME/.aws/emulator" \
      aws-emulator -p "$EMULATOR_PORT" >/dev/null
  fi

  printf 'waiting for AWS Emulator' >&2
  for _ in $(seq 1 60); do
    # The emulator writes its credentials when it starts, so read them again.
    . scripts/env.sh
    if answers; then log " ready on $EMULATOR_URL"; return; fi
    printf '.' >&2; sleep 2
  done
  log ""
  log "AWS Emulator did not answer. Look in $LOG_FILE, or run: docker logs $CONTAINER"
  exit 1
}

down() {
  if [ -f "$PID_FILE" ]; then
    kill "$(cat "$PID_FILE")" 2>/dev/null || true
    rm -f "$PID_FILE"
  fi
  if command -v docker >/dev/null; then
    docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
  fi
  log "AWS Emulator stopped. Its bus and queue went with it."
}

case "${1:-}" in
  up) up ;;
  down) down ;;
  *) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
