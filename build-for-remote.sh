#!/usr/bin/env bash
# Fetches apps.json and the image tag from the remote server, builds the image
# locally, and streams it back. Requires SSH_TARGET (and optionally
# REMOTE_GITOPS_PATH, REMOTE_INSTANCE) in the instance .env file.
#
# Usage: ./build-for-remote.sh [instance] [--fast] [--memory=<limit>]
#
# Add to <instance>.env:
#   SSH_TARGET=user@your-server.example.com
#   REMOTE_GITOPS_PATH=~/frappe-docker-gitops   # optional, this is the default
#   REMOTE_INSTANCE=ckm                         # optional, defaults to local instance name
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

INSTANCE="${1:-erpnext}"
ENV_FILE="$SCRIPT_DIR/${INSTANCE}.env"

if [[ ! -f "$ENV_FILE" ]]; then
  echo "Error: ${INSTANCE}.env not found. Run ./initialize.sh ${INSTANCE} first." >&2
  exit 1
fi

_envval() { grep "^${1}=" "$2" | cut -d= -f2- | sed 's/[[:space:]]*#.*//' | xargs || true; }
SSH_TARGET=$(_envval SSH_TARGET "$ENV_FILE")
REMOTE_GITOPS_PATH=$(_envval REMOTE_GITOPS_PATH "$ENV_FILE")
REMOTE_INSTANCE=$(_envval REMOTE_INSTANCE "$ENV_FILE")
REMOTE_GITOPS_PATH="${REMOTE_GITOPS_PATH:-~/frappe-docker-gitops}"
REMOTE_INSTANCE="${REMOTE_INSTANCE:-$INSTANCE}"

if [[ -z "$SSH_TARGET" ]]; then
  echo "Error: SSH_TARGET is not set in ${INSTANCE}.env." >&2
  echo "Add: SSH_TARGET=user@your-server.example.com" >&2
  exit 1
fi

echo "Fetching config from ${SSH_TARGET}:${REMOTE_GITOPS_PATH} (instance: ${REMOTE_INSTANCE}) ..."

# Sync apps.json from the server (server is the source of truth)
ssh "$SSH_TARGET" "cat ${REMOTE_GITOPS_PATH}/apps.json" > "$SCRIPT_DIR/apps.json"
echo "  apps.json synced"

# Fetch remote env once and sync CUSTOM_IMAGE + CUSTOM_TAG from it
REMOTE_ENV=$(ssh "$SSH_TARGET" "cat ${REMOTE_GITOPS_PATH}/${REMOTE_INSTANCE}.env")

REMOTE_IMAGE=$(echo "$REMOTE_ENV" | grep '^CUSTOM_IMAGE=' | cut -d= -f2- | sed 's/[[:space:]]*#.*//' | xargs)
LOCAL_IMAGE=$(_envval CUSTOM_IMAGE "$ENV_FILE")
if [[ "$REMOTE_IMAGE" != "$LOCAL_IMAGE" ]]; then
  sed -i "s|CUSTOM_IMAGE=.*|CUSTOM_IMAGE=${REMOTE_IMAGE}|" "$ENV_FILE"
  echo "  CUSTOM_IMAGE: $LOCAL_IMAGE → $REMOTE_IMAGE"
else
  echo "  CUSTOM_IMAGE: $REMOTE_IMAGE (unchanged)"
fi

REMOTE_TAG=$(echo "$REMOTE_ENV" | grep '^CUSTOM_TAG=' | cut -d= -f2- | sed 's/[[:space:]]*#.*//' | xargs)
LOCAL_TAG=$(_envval CUSTOM_TAG "$ENV_FILE")
if [[ "$REMOTE_TAG" != "$LOCAL_TAG" ]]; then
  sed -i "s|CUSTOM_TAG=.*|CUSTOM_TAG=${REMOTE_TAG}|" "$ENV_FILE"
  echo "  CUSTOM_TAG: $LOCAL_TAG → $REMOTE_TAG"
else
  echo "  CUSTOM_TAG: $REMOTE_TAG (unchanged)"
fi
echo ""

# Build — forward any --fast / --memory flags
"$SCRIPT_DIR/build.sh" "$INSTANCE" "${@:2}"

# Push to server
"$SCRIPT_DIR/push-to-server.sh" "$INSTANCE" "$SSH_TARGET"
