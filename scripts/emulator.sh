#!/usr/bin/env bash
# Start and stop AWS Emulator, the local stand-in for AWS.
#
#   scripts/emulator.sh up     start it in the background and wait until it answers
#   scripts/emulator.sh down   stop it; the bus and the queue go with it
#
# up uses an aws-emulator already on your PATH. Without one, on Linux and WSL it
# downloads the pinned version into .tools/ and checks AWS's signature, which
# needs curl, gpg, gpgv and dpkg-deb. Without those, and on macOS where there is
# no native package, it runs the emulator in Docker. On Windows, use WSL.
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

can_install() { # the tools the native download and its signature check need
  local tool
  for tool in curl gpg gpgv dpkg-deb; do
    command -v "$tool" >/dev/null || return 1
  done
}

install() {
  local tmp
  tmp="$(mktemp -d)"
  if download "$tmp"; then rm -rf "$tmp"; else rm -rf "$tmp"; exit 1; fi
}

download() { # fetches the pinned package into the folder given, checks it and unpacks it
  local arch package tmp="$1"
  case "$(uname -m)" in
    x86_64) arch=amd64 ;;
    aarch64 | arm64) arch=arm64 ;;
    *) log "No AWS Emulator package for $(uname -m)"; return 1 ;;
  esac
  package="aws-emulator_${EMULATOR_VERSION}-1_${arch}.deb"
  log "Downloading AWS Emulator $EMULATOR_VERSION"
  if ! curl -fsSLo "$tmp/emulator.deb" "$EMULATOR_BASE/$package" ||
     ! curl -fsSLo "$tmp/emulator.deb.sig" "$EMULATOR_BASE/$package.sig" ||
     ! curl -fsSLo "$tmp/key.asc" https://downloads.aws.com/keys/gpg/current.asc; then
    log "Could not download AWS Emulator $EMULATOR_VERSION from $EMULATOR_BASE"; return 1
  fi
  if ! gpg --show-keys --with-colons "$tmp/key.asc" 2>/dev/null | grep -q "^fpr:::::::::$EMULATOR_KEY:"; then
    log "The AWS publishing key does not have the expected fingerprint"; return 1
  fi
  gpg --dearmor < "$tmp/key.asc" > "$tmp/key.gpg" || return 1
  # The signature must be good and made by that key, not by another the key file also holds.
  # gpgv exits non-zero on a bad signature; the check below is what decides.
  gpgv --status-fd 1 --keyring "$tmp/key.gpg" "$tmp/emulator.deb.sig" "$tmp/emulator.deb" > "$tmp/status" 2>/dev/null || true
  if ! grep -aEq "^\\[GNUPG:\\] VALIDSIG ($EMULATOR_KEY .*|.* $EMULATOR_KEY)\$" "$tmp/status"; then
    log "The package is not signed by the AWS publishing key"; return 1
  fi
  rm -rf .tools/aws-emulator && mkdir -p .tools/aws-emulator
  dpkg-deb -x "$tmp/emulator.deb" .tools/aws-emulator
}

background() { # runs the emulator binary given, and remembers its process ID
  mkdir -p .tools
  nohup "$1" -p "$EMULATOR_PORT" > "$LOG_FILE" 2>&1 &
  echo $! > "$PID_FILE"
}

in_docker() {
  if ! command -v docker >/dev/null; then
    log "No aws-emulator on your PATH, and no Docker to run one in."
    log "On Linux and WSL, curl, gpg, gpgv and dpkg-deb let this script download it instead."
    exit 1
  fi
  local arch telemetry=()
  case "$(uname -m)" in arm64 | aarch64) arch=aarch64 ;; *) arch=x86_64 ;; esac
  docker build -t aws-emulator \
    --build-arg "PACKAGE=aws-emulator-${EMULATOR_VERSION}-1-${arch}.rpm" \
    -f scripts/emulator.Dockerfile scripts
  # Pass the telemetry opt-out through, if you set it.
  if [ -n "${EMULATOR_TELEMETRY:-}" ]; then telemetry=(-e EMULATOR_TELEMETRY); fi
  # The emulator writes this run's credentials and certificate under HOME, so
  # the container shares that folder with the tools out here. The 2 GB limit is
  # the one its user guide sets; only this computer can connect.
  mkdir -p "$HOME/.aws/emulator"
  docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
  docker run -d --name "$CONTAINER" --memory=2g --memory-swap=2g \
    -p "127.0.0.1:$EMULATOR_PORT:$EMULATOR_PORT" \
    -e HOME="$HOME" ${telemetry[@]+"${telemetry[@]}"} -v "$HOME/.aws/emulator:$HOME/.aws/emulator" \
    aws-emulator -p "$EMULATOR_PORT" >/dev/null
}

up() {
  if answers; then log "AWS Emulator already answers on $EMULATOR_URL"; return; fi
  if command -v aws-emulator >/dev/null; then
    # Yours, not the pinned one. The tap rule was checked on $EMULATOR_VERSION.
    if ! aws-emulator -v 2>/dev/null | grep -qx "Version: $EMULATOR_VERSION"; then
      log "Using the aws-emulator on your PATH, which is not the pinned $EMULATOR_VERSION."
    fi
    background aws-emulator
  else
    case "$(uname -s)" in
      Linux)
        if "$EMULATOR_BIN" -v 2>/dev/null | grep -qx "Version: $EMULATOR_VERSION"; then
          background "$EMULATOR_BIN"
        elif can_install; then
          install
          background "$EMULATOR_BIN"
        else
          log "No curl, gpg, gpgv and dpkg-deb to download the emulator with, so using Docker."
          in_docker
        fi
        ;;
      Darwin) in_docker ;;
      *)
        # Git Bash rewrites the paths the container shares with the host.
        log "On Windows, run this from WSL."
        exit 1
        ;;
    esac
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
  local pid
  if [ -f "$PID_FILE" ]; then
    pid="$(cat "$PID_FILE")"
    # Only stop it if that process is still the emulator: after a reboot the
    # number can belong to something else.
    if ps -p "$pid" -o args= 2>/dev/null | grep -q aws-emulator; then
      kill "$pid" 2>/dev/null || true
    fi
    rm -f "$PID_FILE"
  fi
  if command -v docker >/dev/null; then
    docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
  fi
  for _ in 1 2 3 4 5; do
    if ! answers; then log "AWS Emulator stopped. Its bus and queue went with it."; return; fi
    sleep 1
  done
  log "Something still answers on $EMULATOR_URL. This script did not start it, so stop it yourself."
  exit 1
}

case "${1:-}" in
  up) up ;;
  down) down ;;
  *) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
