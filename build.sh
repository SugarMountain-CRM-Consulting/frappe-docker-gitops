#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FRAPPE_DOCKER_DIR="$(realpath "$SCRIPT_DIR/../frappe_docker")"

INSTANCE="${1:-erpnext}"
ENV_FILE="$SCRIPT_DIR/${INSTANCE}.env"

CUSTOM_IMAGE=$(grep '^CUSTOM_IMAGE=' "$ENV_FILE" | cut -d= -f2-)
CUSTOM_TAG=$(grep '^CUSTOM_TAG=' "$ENV_FILE" | cut -d= -f2-)

# By default all layers are rebuilt from scratch (--no-cache) to guarantee a
# clean image. Pass --fast to only bust the bench init layer and reuse cached
# OS/dependency layers — useful when iterating on apps.json without a
# Containerfile change.
#
# The build runs inside a transient systemd cgroup (via systemd-run --scope) so
# that an OOM event during the build only kills the build process and never
# affects other running services. Pass --memory=<limit> to override the default
# ceiling of 4G (e.g. --memory=6G on a larger server).
FAST=false
MEMORY_LIMIT="4G"
for arg in "$@"; do
  [[ "$arg" == "--fast" ]] && FAST=true
  [[ "$arg" == --memory=* ]] && MEMORY_LIMIT="${arg#--memory=}"
done

if [[ "$FAST" == true ]]; then
  CACHE_OPTS=(--build-arg "CACHE_BUST=$(date +%s)")
else
  CACHE_OPTS=(--no-cache)
fi

systemd-run --scope \
  -p MemoryMax="${MEMORY_LIMIT}" \
  -p MemorySwapMax="${MEMORY_LIMIT}" \
  -- \
  docker build \
    --secret id=apps_json,src="$SCRIPT_DIR/apps.json" \
    --tag="${CUSTOM_IMAGE}:${CUSTOM_TAG}" \
    "${CACHE_OPTS[@]}" \
    --file="$FRAPPE_DOCKER_DIR/images/custom/Containerfile" \
    "$FRAPPE_DOCKER_DIR"

echo ""
echo "Image built: ${CUSTOM_IMAGE}:${CUSTOM_TAG}"
echo ""
echo "Tip: pass --fast to reuse cached OS/dependency layers (only busts bench init)."
echo ""
echo "Note: after deploying this image, run ./sync-assets.sh if assets do not"
echo "load correctly in the browser (CSS/JS 404s). This syncs assets.json with"
echo "the new image's hashed files without a full recompile."
