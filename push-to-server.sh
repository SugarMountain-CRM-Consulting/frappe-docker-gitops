#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ $# -lt 2 ]]; then
  echo "Usage: $0 <instance> <ssh-target>"
  echo ""
  echo "  <instance>    Instance name (e.g. dev, ckm)"
  echo "  <ssh-target>  SSH destination (e.g. user@prod.example.com)"
  echo ""
  echo "Streams the locally built image to the remote host over SSH."
  echo "Build the image first with: ./build.sh <instance>"
  exit 1
fi

INSTANCE="$1"
SSH_TARGET="$2"
ENV_FILE="$SCRIPT_DIR/${INSTANCE}.env"

if [[ ! -f "$ENV_FILE" ]]; then
  echo "Error: ${INSTANCE}.env not found." >&2
  exit 1
fi

CUSTOM_IMAGE=$(grep '^CUSTOM_IMAGE=' "$ENV_FILE" | cut -d= -f2-)
CUSTOM_TAG=$(grep '^CUSTOM_TAG=' "$ENV_FILE" | cut -d= -f2-)

IMAGE_SIZE=$(docker image inspect "${CUSTOM_IMAGE}:${CUSTOM_TAG}" --format='{{.Size}}')
echo "Streaming ${CUSTOM_IMAGE}:${CUSTOM_TAG} → ${SSH_TARGET} ($(numfmt --to=iec $IMAGE_SIZE) uncompressed) ..."
echo ""

SSH_OPTS="-o ServerAliveInterval=30 -o ServerAliveCountMax=20"

if command -v pv &>/dev/null; then
  docker save "${CUSTOM_IMAGE}:${CUSTOM_TAG}" \
    | pv -s "$IMAGE_SIZE" -i 1 \
    | gzip \
    | ssh $SSH_OPTS "${SSH_TARGET}" 'gunzip | docker load'
else
  echo "Tip: install pv for a progress bar (apt install pv)"
  docker save "${CUSTOM_IMAGE}:${CUSTOM_TAG}" \
    | gzip \
    | dd status=progress \
    | ssh $SSH_OPTS "${SSH_TARGET}" 'gunzip | docker load'
fi

echo ""
echo "Done. ${CUSTOM_IMAGE}:${CUSTOM_TAG} is now available on ${SSH_TARGET}."
echo ""
echo "On the server, bring services up with the new image:"
echo "  ./up.sh ${INSTANCE}"
echo "Then run migrations:"
echo "  ./migrate.sh ${INSTANCE}"
