# RAG M2 handoff (state at step 2.2 complete)

Read this first in a new chat. Governing doc: ADR-003 (RunShore ASK AI retrieval as an SRE-run service).
Repo: `~/runshore-v2-containerd`, branch `work/containerd-runtime`. Nothing is pushed.

## Method (mandatory)
One script per step in `tools/`, run on the Mac. Show every command with a `$ ` prefix. Prompt:
"(Type y and Enter. Do not paste other commands while this waits.)". Log to `logs/rag/` (git-ignored),
copy output with pbcopy, save the script to `~/Downloads` before asking. Back up changed files, roll back
on a failed gofmt, vet, test or build. Complete replacement files, one change at a time. Idempotent.
No secrets printed or committed. No personal identity in the repo (commit as `RunShore <linick@runshore.co.uk>`
with `-c user.name/-c user.email`, never change git config). Never touch `secure.sh`. When checks pass, commit
without a second prompt. Interview-style explanations go after each implemented section, not before.

## Decisions made
- Embedding model: bge-small-en-v1.5 (384-d, MIT).
- Server: Text Embeddings Inference (TEI) as a K3s pod.
- DEMO: the pod starts on first use; lexical search is the always-available fallback.
- Proposed, not yet in the ADR: a minimum relevance threshold ("I found nothing"), to go in M3 beside the fallback.

## Done
- M1 (commits 01cefdd, c15992c, 659b793): retrieval harness, 43 cases, lexical baseline hit@5 31/32 (96.9%), MRR 0.885.
  Files: `ui/backend/ai/retrieval_eval_test.go`, `retrieval_cases_test.go`, `eval/retrieval_cases.json`, `docs/ai/retrieval/`.
- M2 step 2.1 (e7c8ca1): host facts, `tools/rag-m2-01-hosts.sh`.
  Lima: 16 GiB, 8 CPUs, about 8.9 GB available, 21 GB disk free, K3s v1.37.3 on containerd 2.3.7.
  Laptop WSL: 4.9 GB RAM, 3.6 GB available, 4 CPUs, K3s node only hours old; this is the tight host.
  Docker Hub, ghcr.io and Hugging Face were reachable from the Mac.
- M2 step 2.2 (e7c8ca1): `ui/backend/ai/chunk.go` + `chunk_test.go`, not used by Ask AI yet.
  `chunkFile(source, text) []knowledgeChunk` (ID, Source, Heading, LineStart, LineEnd, Text, Hash; `EmbedText()`).
  Limits: min 200, max 1500 chars. 387 chunks over the 51 manifest files, median 627, max 1499.
  ID = `<file>#<heading-slug>#<ordinal>`; Hash = SHA-256 of EmbedText.

## Next
- 2.3: index file format (versioned, vectors in a file searched in memory, no new database or dependency) and
  `rag-index-build.sh` with a fake deterministic embedder. Gate: the second run changes nothing (only chunks whose Hash changed are re-embedded).
- 2.4: TEI pod manifest for K3s (memory request about 512 Mi, limit about 768 Mi) + stdlib HTTP client.
- 2.5: measure real memory on Lima and the laptop with the real model; the gate for M2.
- Then M3 hybrid behind a flag (`lexical`/`hybrid`/`vector`), timeout, circuit breaker, fallback, citations.

## Known facts to keep
- The deployed corpus is only the files in `knowledge/manifest.txt` (51 entries; 7 are empty).
- `.gitignore` ignores any folder named `rag/` and `**/logs/`, so docs live in `docs/ai/retrieval/`.
- `PRE_REQUISITES.md` is staged and not part of this work; leave it.
