#!/usr/bin/env bash
# Serve the committed test arena (tests/data/arena) on 127.0.0.1 with DH-lab's arena server image.
#   IMAGE_REPO=<registry>/<project> bash scripts/arena_serve.sh [port]     (port default 8199)
# The image is internal to the National Library (amd64; runs under emulation on Apple silicon).
# Stop with:  docker rm -f arena-test
set -euo pipefail
: "${IMAGE_REPO:?set IMAGE_REPO=<registry>/<project>}"
PORT="${1:-8199}"
ARENA="$(cd "$(dirname "$0")/../tests/data/arena" && pwd)"
docker rm -f arena-test >/dev/null 2>&1 || true
docker run -d --name arena-test --platform linux/amd64 \
  -e POSTINGS_CONFIG=/data/postings/config.json -e POSTINGS_SO_PATH=/tmp/postings_native.so \
  -e POSTINGS_QUERY_ENGINE=arena -e POSTINGS_PYTHON_SHARD_WORKERS=2 \
  -e POSTINGS_METADATA_DB=/data/postings/corpus_meta.db \
  -v "$ARENA":/data/postings:ro -v "$ARENA":/data/arena:ro \
  -p "127.0.0.1:$PORT:8000" "$IMAGE_REPO/backend-server:${SERVER_TAG:-be4e455}" >/dev/null
for _ in $(seq 120); do
  curl -sf -m 2 "localhost:$PORT/health" >/dev/null 2>&1 && break
  sleep 1
done
curl -s -m 30 "localhost:$PORT/near_query" -H 'Content-Type: application/json' \
  -d '{"terms": ["Peer", "Gynt"], "window": 5, "mode": "count"}' | cut -c1-80
echo
echo "Server: http://127.0.0.1:$PORT/docs   Stop: docker rm -f arena-test"
