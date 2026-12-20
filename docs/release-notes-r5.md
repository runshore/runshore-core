# Release notes: r5 (Ask AI knowledge boundary and hybrid search)

Date: 2026-12-19. Decision record: `docs/ai/retrieval/adr-rag-retrieval-decision.md`.

## What changed

- **Approved corpus.** Ask AI reads only the files in `knowledge/manifest.txt`: 39 shipped, 15 held until a
  customer-safe version exists. The release build verifies its own index against this list and rejects an
  old or mismatched index instead of mixing it in.
- **Hybrid search.** Keyword and meaning-based (vector) results are merged. If the embedding service (TEI)
  is off, slow or does not match the index, Ask AI uses keyword search alone.
- **Search status.** The Ask AI tab shows which search is active and why (`GET /api/v1/ai/search-status`).
  It is read-only and never shows addresses, ports, paths or error text.
- **Citations.** Answers cite the file, heading and line range. A path the model invents is flagged.
- **Weak-match flag.** When the best keyword match is weak, the model is told so and the tab says so.
- **Safety.** Tests cover the closed read-only tool set, untrusted-text marking and prompt injection.
  Fixed: a bearer token in an `Authorization: Bearer ...` string was not redacted before reaching the model.
- **TEI control.** `scripts/maintenance/tei_control.sh status|on|off` (idempotent). It never uses the
  current kubectl context and refuses cloud clusters unless `TEI_ALLOW_CLOUD=1`.

## Measured (real model, 39 files, 303 chunks, 83 cases)

| Mode | Found in top 5 (38 answerable) | MRR |
| --- | --- | --- |
| keyword | 38 | 0.882 |
| vector | 37 | 0.893 |
| hybrid | 38 | 0.969 |

The case set is small and written by the project. Re-measure with `RAG_EVAL_MODES=1` after changing the
corpus or model.

## Known limits

- 15 sources are held, so questions about them are answered as "not in the documents".
- TEI is off by default. There is no on/off button in the UI yet; use the script.
- Lint: 144 errors in 49 files exist from before r5; r5 added none.
- Nothing from r5 has been pushed.
