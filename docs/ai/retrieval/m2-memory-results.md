# RAG M2 gate: embedding service memory (step 2.5)

Measured 2026-12-14 14:22 GMT by `tools/rag-m2-06-tei-measure.sh` (Mac, reaching Lima and the laptop WSL).
Service: `platform/ai/embeddings/kubernetes/tei-embeddings.yaml` - TEI cpu-1.9.4, BAAI/bge-small-en-v1.5 @ 5c38ec7,
memory request 512Mi / limit 768Mi. Load: all 387 chunks of the knowledge bundle in batches of 32,
once sequentially and once 4 requests at a time. Memory is the pod's cgroup (sampled every 0.5 s, and the kernel's peak).

## Verdict: FAIL
- Lima: FAIL (peak 755 MiB > 691)
- Laptop: FAIL (peak 699 MiB > 691)
- Real index on the Mac: FAIL (Lima did not forward port 18080 to the Mac)
- Gate rule: Ready, all requests HTTP 200, no restart or OOM kill, peak <= 691 MiB (90% of the limit).

## Measurements
| Host | CPUs / RAM MiB | Free before MiB | Ready s | Idle MiB | Peak MiB (kernel) | Peak MiB (sampled) | Texts/s (seq) | Parallel x4 s | Errors / restarts | Memory source |
|---|---|---|---|---|---|---|---|---|---|---|
| Lima (runshore-linux) | 8 / 15989 | 11722 | 29 | 428 | 755 | 754 | 5.6 | 75.8 | 0 / 0 | host |
| Laptop WSL | 4 / 4920 | 3660 | 220 | 401 | 699 | 698 | 2.8 | 123.9 | 0 / 0 | host |

Ready s includes the first image pull and model download on a host that did not have them yet.

## Sizing suggested by these numbers (not applied)
request 576Mi (idle 428 MiB + 20%), limit 1024Mi (peak 755 MiB + 30%), rounded up to 64Mi; manifest today: 512Mi / 768Mi.

## Next
Fix what failed above and re-run `tools/rag-m2-06-tei-measure.sh`; M3 waits for a PASS.
