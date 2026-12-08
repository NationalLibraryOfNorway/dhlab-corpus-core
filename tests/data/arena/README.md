# The test database as an arena

The documents of the test database in `../db` (9 books, 3 newspaper issues, 3 periodical issues, all in the
public domain; see `../db/README.md`) built into the storage format of DH-lab's arena corpus engine. The full
collection is built in exactly the same way: same source format, same build, same server. Here it is small
enough to read every table by hand, to serve on a laptop, and to test a client against.

The files were made with `scripts/arena_testdb.sh` (build `backend-build:463cf55`, metadata with
backend-metadata, served with `backend-server:be4e455`). The build tools are internal to the National Library, so
the script documents how the files were made but cannot be run outside it. The files themselves need nothing
but SQLite to read.

## Files

| File | What |
|---|---|
| `test_v1_<i>_arena.db` | shard i: word list (`words`), document list (`urns`), positions of each word per document (`word_unigrams`), as Roaring bitmaps |
| `test_v1_<i>_blk128.db` | the text layer of shard i: the token sequence of each document in blocks of 128 tokens (`token_blocks`), lengths (`book_structure`) |
| `test_v1_<i>_docuni.db` | the column side: per document, which words occur and how often (`doc_unigrams`), for frequency lists and vocabularies |
| `corpus_meta.db` | metadata as bitmaps per key and value (`postings`), year index, URN map and a document table |
| `config.json` | server configuration listing the shards by their paths inside the server container (`/data/arena/...`) |

One shard per source file: shard 0 is `alto_100000000_100000000.db`, and so on in dhlabid order (the
`source_file` row of each shard's `meta` table says which). Every file has a `meta` table with the build id,
format versions and counts.

## Using the files

- **Read them directly.** `sqlite3 test_v1_0001_arena.db "select * from meta"`. Positions and document lists are
  serialized Roaring bitmaps (`pyroaring.BitMap.deserialize`).
- **Serve them** (inside the National Library, with the server image):
  ```bash
  docker run -d --name arena-test -e POSTINGS_CONFIG=/data/postings/config.json \
    -e POSTINGS_QUERY_ENGINE=arena -e POSTINGS_METADATA_DB=/data/postings/corpus_meta.db \
    -v "$PWD":/data/postings:ro -v "$PWD":/data/arena:ro -p 127.0.0.1:8199:8000 <registry>/<project>/backend-server:be4e455
  curl -s localhost:8199/near_query -H 'Content-Type: application/json' \
    -d '{"terms": ["Peer", "Gynt"], "window": 5, "mode": "count"}'
  ```
- **Expected answers** (useful as test fixtures): `Peer` near `Gynt` within 5 tokens gives 1074 pairs in 2 books;
  `/dispersion_stats` for `og` over the 9 books at chunk size 300 gives tf 4460 (hits in whole chunks); `/metadata` for 200000001 gives Christiania-Posten, 1852,
  `digavis`.

## Handoff for agents (and people) working in this repository

Read this before changing anything here.

- **What this is.** Fixtures in the arena format, derived from `../db`. They are not used by this repository's
  own code or tests (dhlab-corpus-core reads `../db` directly); they are here so that clients and tools can be
  tested against the arena engine with open data.
- **Do not edit the files by hand.** They are build output and must stay consistent with each other (ids, counts,
  checksums in `meta`). If `../db` changes, rebuild with `scripts/arena_testdb.sh` inside the National Library,
  and replace all files together.
- **Open data only.** Every document is in the public domain (checked 2026-05-11, see `../db/README.md`). Never
  add documents that are not, and never add internal hostnames, registry names, paths or credentials to files,
  scripts or commits in this public repository; the script takes the registry from `IMAGE_REPO`.
- **Identifiers.** Documents are identified by dhlabid; the first digit gives the document type (1 books,
  2 newspapers, 3 periodicals). URNs are metadata, not keys.
- **Formats.** The arena layout is `rank_unigrams_v1`, the text layer `blocks_sidecar_v2`, the column side
  `doc_unigrams_v1`, the metadata `corpus_meta_v2` (all given in the `meta` tables). Casefolding is Python
  `str.casefold`. Word ids are local to a shard (`token_id_regime: shard_local:1`): the same word can have
  different ids in different shards, so join on the word form, never on the id across shards.
- **Where things live.** The build (`backend-build`), the server (`backend-server`), the metadata build
  (`backend-metadata`) and the format contracts (`backend-db`) are internal repositories of DH-lab at the National
  Library of Norway. Ask the DH-lab team for access or for questions about the formats.
