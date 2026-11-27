#!/usr/bin/env bash
# Deploys (or rolls back to) an exact released version on this server.
#
#   ./deploy.sh v1.2.0      deploy version 1.2.0 (the tag created by the Release workflow)
#   ./deploy.sh --rollback  go back to the version that was running before the last deploy
#   ./deploy.sh --status    show which version is running
#
# A rollback is just a deploy of the previous tag: images are immutable, nothing is rebuilt.
# Database migrations only go forward and are written to be safe for the previous version (see
# docs/operations/ci-cd.md), so rolling the application back never needs a database rollback.
set -euo pipefail
cd "$(dirname "$0")"

COMPOSE=(docker compose --env-file .env.production -f compose.prod.yml)
STATE_DIR=".state"; mkdir -p "$STATE_DIR"
CURRENT_FILE="$STATE_DIR/current-tag"; PREVIOUS_FILE="$STATE_DIR/previous-tag"

[ -f .env.production ] || { echo "Missing .env.production (copy .env.production.example and fill it in)"; exit 1; }

case "${1:-}" in
  --status)
    echo "running: $(cat "$CURRENT_FILE" 2>/dev/null || echo none)  previous: $(cat "$PREVIOUS_FILE" 2>/dev/null || echo none)"
    "${COMPOSE[@]}" ps
    exit 0 ;;
  --rollback)
    [ -s "$PREVIOUS_FILE" ] || { echo "No previous version recorded, nothing to roll back to."; exit 1; }
    TAG="$(cat "$PREVIOUS_FILE")"
    echo "Rolling back to $TAG" ;;
  "")
    echo "Usage: $0 <version-tag> | --rollback | --status"; exit 1 ;;
  *)
    TAG="$1" ;;
esac

# Images are published as "1.2.0" (without the v) by the Release workflow.
IMAGE_TAG="${TAG#v}"
[[ "$IMAGE_TAG" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Not a version like v1.2.0: $TAG"; exit 1; }
export IMAGE_TAG

echo "== Pulling images for $IMAGE_TAG (nothing changes if this fails)"
"${COMPOSE[@]}" pull backend frontend

# A database dump first: a release may contain a migration.
if "${COMPOSE[@]}" ps --status running --services 2>/dev/null | grep -qx postgres; then
  echo "== Backing up the database before changing anything"
  ./backup.sh
fi

echo "== Starting version $IMAGE_TAG"
PREVIOUS="$(cat "$CURRENT_FILE" 2>/dev/null || true)"
"${COMPOSE[@]}" up -d --remove-orphans

echo "== Waiting for the backend to report ready (up to 3 minutes)"
for _ in $(seq 1 36); do
  if [ "$("${COMPOSE[@]}" ps --format '{{.Health}}' backend 2>/dev/null)" = "healthy" ]; then
    [ -n "$PREVIOUS" ] && [ "$PREVIOUS" != "$IMAGE_TAG" ] && echo "$PREVIOUS" > "$PREVIOUS_FILE"
    echo "$IMAGE_TAG" > "$CURRENT_FILE"
    echo "== Version $IMAGE_TAG is running and healthy."
    exit 0
  fi
  sleep 5
done

echo "!! The backend did not become healthy. Recent log lines:"
"${COMPOSE[@]}" logs --tail 40 backend || true
[ -n "$PREVIOUS" ] && echo "!! Roll back with:  ./deploy.sh --rollback" || true
exit 1
