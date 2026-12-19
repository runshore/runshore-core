# RAG M2 index file format (step 2.3)

Governing doc: ADR-003. Code: `ui/backend/ai/index.go` (tests and fake embedder: `index_test.go`).
Build: `bash tools/rag-index-build.sh` (Mac). Output: `rag/index/knowledge-index.json`, git-ignored, never committed.
Ask AI query-time vector and hybrid retrieval load the generated index through `ui/backend/ai/rag_runtime.go`. The index remains git-ignored and is deployed as a generated runtime artifact.

## File
One JSON file, no timestamps (the same chunks and vectors always give the same bytes).

| Field | Meaning |
|---|---|
| `format`, `version` | `runshore-rag-index`, `1`. Another version is rejected on load and rebuilt from scratch. |
| `model`, `dims` | Embedder name and vector size. A change re-embeds every chunk. |
| `chunk_min_chars`, `chunk_max_chars` | Chunker limits used (200 / 1500). |
| `chunks[]` | `id`, `source`, `heading`, `line_start`, `line_end`, `hash`, `text`, `vector` (float32 array). |

## Rules
- Incremental: a chunk whose `hash` (SHA-256 of its embed text) is in the previous index keeps its vector; only new or changed chunks go to the embedder, in batches of 32.
- Checked: every vector has `dims` values and no NaN/Inf; IDs are unique; a bad embedder reply stops the build.
- Atomic: written to a temp file in the same folder, then renamed; skipped when the bytes are unchanged.
- Search: the whole file is loaded into memory; cosine similarity by brute force, best first (`nearest`).

## Measured on the knowledge bundle (fake embedder, 384 dims)
| Measure | Value |
|---|---|
| Chunks | 387 |
| Index file size | 2247995 bytes |
| Rebuild with no source change | 0 chunks embedded, file not rewritten |

The fake embedder (`fake-sha256-384`) derives vectors from SHA-256 of the text: deterministic and offline,
but the vectors have no meaning. Step 2.4 swaps in bge-small-en-v1.5 served by TEI; the file format stays the same.
