#!/usr/bin/env bash
# A complete small arena from open data, to test the whole setup end to end on any machine with docker:
# build (arena + blk128), docuni, metadata, server config, a server on localhost and a few test calls.
#
#   bash testdb.sh <work-dir> [port]          (port default 8199, bound to 127.0.0.1 only)
#
# Data: the public-domain test database in tests/data/db (9 books, 3 newspaper issues and 3 periodical issues in
# the alto_<lo>_<hi>.db source format, plus metadata.db). The result of a run is committed in tests/data/arena.
#
# Needs: docker, curl, python3, and IMAGE_REPO=<registry>/<project> in the environment. The images backend-build
# and backend-server (DH-lab's arena corpus engine) and backend-metadata are internal to the National Library;
# outside it this script documents how tests/data/arena was made, but cannot be run. Metadata (corpora, trend lines, /metadata) also needs a checkout of
# backend-metadata: BACKEND_METADATA=<path>; without it the server runs without metadata.
# Stop the server afterwards with:  docker rm -f arena-test
set -euo pipefail
WORK="$(mkdir -p "${1:?bruk: bash testdb.sh <work-dir> [port]}" && cd "$1" && pwd)"
PORT="${2:-8199}"
HERE="$(cd "$(dirname "$0")" && pwd)"
: "${IMAGE_REPO:?set IMAGE_REPO=<registry>/<project>}"
BUILD_SH="${BUILD_SH:?set BUILD_SH to start/build.sh of the arena start scripts}"
SERVER_IMG=$IMAGE_REPO/backend-server:${SERVER_TAG:-be4e455}
FAMILY=test_v1
RUN="$WORK/run"

echo "== 1. test data"
TESTDB_DIR="${TESTDB_DIR:-$HERE/../tests/data/db}"
TESTDB_DIR="$(cd "$TESTDB_DIR" && pwd)"
ls "$TESTDB_DIR"/alto_*.db >/dev/null

echo "== 2. build and docuni (family $FAMILY)"
# build.sh reads local.env next to itself, so it runs from a copy with its own local.env (source = test data)
mkdir -p "$WORK/bin"
cp "$BUILD_SH" "$WORK/bin/build.sh"
printf 'IMAGE_REPO=%s\nSOURCE_DIR=%s\n' "$IMAGE_REPO" "$TESTDB_DIR" > "$WORK/bin/local.env"
B=(env JOBS=2 CPUS=2 MEMORY=4g bash "$WORK/bin/build.sh")
if [ ! -f "$RUN/$FAMILY/plan.sqlite" ]; then "${B[@]}" plan "$RUN" "$FAMILY" >/dev/null; fi
"${B[@]}" build "$RUN" "$FAMILY" >/dev/null
[ "$(docker wait "build-$FAMILY")" = 0 ] || { docker logs --tail 20 "build-$FAMILY"; exit 1; }
"${B[@]}" docuni "$RUN" "$FAMILY" >/dev/null
[ "$(docker wait "docuni-$FAMILY")" = 0 ] || { docker logs --tail 20 "docuni-$FAMILY"; exit 1; }
docker rm "build-$FAMILY" "docuni-$FAMILY" >/dev/null
"${B[@]}" status "$RUN" "$FAMILY" | grep -E '"shards"|"books"|"tokens"|"done"|docuni'

echo "== 3. metadata"
mkdir -p "$RUN/server"
META=()
if [ -n "${BACKEND_METADATA:-}" ]; then
  docker run --rm --user "$(id -u):$(id -g)" -v "$BACKEND_METADATA":/meta:ro -v "$TESTDB_DIR":/src:ro \
    -v "$RUN/server":/out -w /meta --entrypoint sh "$SERVER_IMG" -c '
    python main.py --input-db /src/metadata.db --input-table metadata_core --id-column dhlabid \
      --output-db /out/postings.sqlite --output-table postings --skip-empty-values \
      --explode authors=/ --explode subjects=/ --explode ddc=/ \
      --exclude-columns urn,oaiid,sesamid,isbn10 --lang-column "" --top-n 5 >/dev/null &&
    python build_server_meta.py --postings /out/postings.sqlite --core /src/metadata.db --out /out/corpus_meta.db'
  META=(-e POSTINGS_METADATA_DB=/data/postings/corpus_meta.db)
else
  echo "BACKEND_METADATA not set: no metadata (corpora, trend lines and /metadata will not work)"
fi

echo "== 4. server config"
python3 - "$RUN" "$FAMILY" <<'PY'
import json, pathlib, sys
run, fam = pathlib.Path(sys.argv[1]), sys.argv[2]
arenas = sorted(p.name for p in (run / fam / "out").glob("*_arena.db"))
paths = [f"/data/arena/{n}" for n in arenas]
cfg = {"postings_dbs": paths, "arena_dbs": paths,
       "sidecar_dbs": [p.replace("_arena.db", "_blk128.db") for p in paths],
       "words_db": "", "ext_path": "/tmp/postings_native.so", "default_schema": "unigrams"}
(run / "server" / "config.json").write_text(json.dumps(cfg, indent=1) + "\n")
print(f"{len(arenas)} shards")
PY

echo "== 5. server on 127.0.0.1:$PORT"
docker rm -f arena-test >/dev/null 2>&1 || true
docker run -d --name arena-test \
  -e POSTINGS_CONFIG=/data/postings/config.json -e POSTINGS_SO_PATH=/tmp/postings_native.so \
  -e POSTINGS_PYTHON_SHARD_WORKERS=2 -e POSTINGS_QUERY_ENGINE=arena \
  ${META[@]+"${META[@]}"} \
  -v "$RUN/server":/data/postings:ro -v "$RUN/$FAMILY/out":/data/arena:ro \
  -p "127.0.0.1:$PORT:8000" "$SERVER_IMG" >/dev/null
for _ in $(seq 60); do
  curl -sf -m 2 "localhost:$PORT/health" >/dev/null 2>&1 && break
  sleep 1
done

echo "== 6. test calls"
call() { curl -s -m 30 "localhost:$PORT$1" -H 'Content-Type: application/json' -d "$2"; echo; }
echo "-- near_query (Peer NEAR Gynt, 5)"
call /near_query '{"terms": ["Peer", "Gynt"], "window": 5, "mode": "count"}' | cut -c1-120
echo "-- concordance_public (2 lines)"
call /concordance_public '{"terms": ["Peer"], "limit": 2}' | python3 -c 'import json,sys; d=json.load(sys.stdin); print("lines", d["lines"], "books", d["books"])'
echo "-- dispersion_stats (9 books)"
call /dispersion_stats '{"dhlabids": [100000000,100000001,100000002,100000003,100000004,100000005,100000006,100000007,100000008], "terms": ["og", "Peer"], "chunkSizes": [300]}' \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); [print(l, "tf", r[0]["tf"], "fanoWithin %.2f fanoBetween %.2f" % (r[0]["fanoWithin"], r[0]["fanoBetween"])) for l, r in zip(d["labels"], d["stats"])]'
if [ ${#META[@]} -gt 0 ]; then
  echo "-- near_query year-count (og)"
  call /near_query '{"terms": ["og"], "mode": "year-count"}' | cut -c1-120
  echo "-- metadata"
  call /metadata '{"dhlabids": [200000001], "fields": ["title", "year", "doctype"]}'
fi
echo "Done. Server: http://127.0.0.1:$PORT/docs   Stop: docker rm -f arena-test"
