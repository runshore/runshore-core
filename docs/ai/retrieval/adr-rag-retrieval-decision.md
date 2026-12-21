# ADR (RAG retrieval): hybrid search, keyword fallback, pinned embedding model

**Status:** Accepted
**Date:** 2026-12-19
**Decided by:** RunShore project owner
**Numbering note:** the RAG code and docs call this decision "ADR-003". The repo also has
`ai/md/ADR-003-capability-catalogue.md` and `knowledge/adr/ADR_0003_EXECUTION_PLANS.md`, which are
different decisions. This file is named by topic so it does not collide with them.

## Context

Ask AI answers from a fixed set of RunShore documents (the corpus, listed in `knowledge/manifest.txt`).
Keyword (lexical) search is fast and needs no extra service, but misses questions worded differently
from the documents. Vector search matches meaning, but needs an embedding service (TEI) and can miss
exact terms.

There is no vector database server. The index is a plain file (`rag/index/knowledge-index.json`)
loaded into memory by the Go backend. TEI only turns text into 384 numbers.

## Decision

1. **Hybrid retrieval by default.** Keyword and vector results are merged with reciprocal rank
   fusion (constant 60, 20 vector candidates, top 5). `RAG_RETRIEVAL_MODE` can force `lexical`,
   `vector` or `hybrid`.
2. **Keyword search is always available.** If TEI is off, slow, or the index does not match,
   Ask AI uses keyword search alone and says so (`GET /api/v1/ai/search-status`, shown in the tab).
3. **The embedding model is pinned.** The index records `model@revision`
   (`BAAI/bge-small-en-v1.5@5c38ec7c405ec4b44b94cc5a9bb96e735b38267a`). An index is used only if it
   matches the running TEI exactly.
4. **The corpus is an approved list.** Only files in `knowledge/manifest.txt` are indexed. Held
   sources stay out until the owner supplies a customer-safe version.
5. **The weak-match flag stays keyword-based.** Vector scores do not separate covered from uncovered
   questions (see below).
6. **TEI is off by default** and is started and stopped with `scripts/maintenance/tei_control.sh`,
   which refuses cloud clusters unless explicitly overridden.

## Evidence

Measured on the final r5 build with the real model (39 files, 303 chunks, 83 cases: 38 answerable,
15 whose answer is in a held document, 30 with no answer in the documents):

| Mode | Found in top 5 | MRR |
| --- | --- | --- |
| keyword | 38/38 | 0.882 |
| vector | 37/38 | 0.893 |
| hybrid | 38/38 | 0.969 |

Top vector scores: answerable 0.679 to 0.901, not in the documents 0.433 to 0.819. The ranges
overlap, so a vector score alone cannot decide coverage.

Limits: the case set is small and was written by the project, and the weak-match rule was chosen on
the same cases. Re-measure when the corpus or model changes
(`RAG_EVAL_MODES=1`, see `ui/backend/ai/retrieval_modes_test.go`).

## Alternatives considered

- **Keyword only.** Simplest, but weaker on paraphrased questions. It remains the fallback.
- **Vector only.** Missed one answerable case and needs TEI to be running at all times.

## Consequences

- Releases build and verify their own index; an old index is rejected, not mixed in.
- Changing the model or its revision means rebuilding the index.
- Customers can run Ask AI without TEI and get keyword search, with the status line saying so.
- A UI button to switch TEI on or off is not part of this decision; it needs a separate review
  of the cluster permission it would require.
