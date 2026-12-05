# Shared settings. Sourced by the other scripts.
# By default everything points at AWS Emulator on https://127.0.0.1:9297.
# Set USE_REAL_AWS=1 to use your normal AWS profile instead.

: "${BUS:=orders-bus}"
: "${TAP_QUEUE:=streamview-tap}"
: "${TAP_RULE:=streamview-tap-all}"
: "${EMULATOR_PORT:=9297}"
: "${EMULATOR_URL:=https://127.0.0.1:$EMULATOR_PORT}"
EMULATOR_DIR="$HOME/.aws/emulator/$EMULATOR_PORT"

if [ "${USE_REAL_AWS:-0}" != "1" ]; then
  unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_PROFILE
  if [ -f "$EMULATOR_DIR/emulator_credentials" ]; then
    # Files that AWS Emulator writes when it starts.
    export AWS_SHARED_CREDENTIALS_FILE="$EMULATOR_DIR/emulator_credentials"
    export AWS_CONFIG_FILE="$EMULATOR_DIR/config"
    export AWS_CA_BUNDLE="$EMULATOR_DIR/ca.pem"
  else
    # Any other emulator on EMULATOR_URL that accepts dummy keys.
    export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test
  fi
  export AWS_EC2_METADATA_DISABLED=true AWS_DISABLE_HOST_PREFIX_INJECTION=true
  # Keep calls to the local emulator away from any HTTPS proxy you have set.
  export NO_PROXY="127.0.0.1,localhost${NO_PROXY:+,$NO_PROXY}" no_proxy="127.0.0.1,localhost${no_proxy:+,$no_proxy}"
  # AWS Emulator doesn't separate Regions, so keep to the one its config uses.
  export AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1
  # Passed as a flag, because AWS CLI v1 ignores AWS_ENDPOINT_URL for SQS.
  aws() { command aws --endpoint-url "$EMULATOR_URL" "$@"; }
fi
export AWS_PAGER=""

log() { printf '%s\n' "$*" >&2; }

tap_queue_url() {
  aws sqs get-queue-url --queue-name "$TAP_QUEUE" --query QueueUrl --output text
}
