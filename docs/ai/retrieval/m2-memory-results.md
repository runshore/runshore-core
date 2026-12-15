# RAG M2 gate: embedding service memory (step 2.5)

Measured 2026-12-15 10:42 GMT by `tools/rag-m2-06-tei-measure.sh` (Mac, reaching Lima and the laptop WSL).
Service: `platform/ai/embeddings/kubernetes/tei-embeddings.yaml` - TEI cpu-1.9.4, BAAI/bge-small-en-v1.5 @ 5c38ec7,
memory request 576Mi / limit 1024Mi. Load: all 387 chunks of the knowledge bundle in batches of 32,
once sequentially and once 4 requests at a time. Memory is the pod's cgroup (sampled every 0.5 s, and the kernel's peak).

## Verdict: PASS
- Lima: PASS (peak 762 MiB <= 921)
- Laptop: PASS (peak 643 MiB <= 921)
- Real index on the Mac: PASS (387 chunks embedded in 90795 ms; rebuild embedded 0)
- Gate rule: Ready, all requests HTTP 200, no restart or OOM kill, peak <= 921 MiB (90% of the limit).

## Measurements
| Host | CPUs / RAM MiB | Free before MiB | Ready s | Idle MiB | Peak MiB (kernel) | Peak MiB (sampled) | Texts/s (seq) | Parallel x4 s | Errors / restarts | Memory source |
|---|---|---|---|---|---|---|---|---|---|---|
| Lima (runshore-linux) | 8 / 15989 | 10000 | 5 | 423 | 762 | 761 | 4.9 | 104.9 | 0 / 0 | host |
| Laptop WSL | 4 / 4920 | 3659 | 22 | 327 | 643 | 643 | 2.2 | 126.1 | 0 / 0 | host |

Ready s includes the first image pull and model download on a host that did not have them yet.

## Sizing suggested by these numbers (not applied)
request 512Mi (idle 423 MiB + 20%), limit 1024Mi (peak 762 MiB + 30%), rounded up to 64Mi; manifest today: 576Mi / 1024Mi.

## Next
M2 is complete. M3: hybrid search behind a flag (lexical / hybrid / vector) with timeout, circuit breaker, lexical fallback and citations.
