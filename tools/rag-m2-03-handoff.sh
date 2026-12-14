#!/usr/bin/env bash
# rag-m2-03-handoff.sh - RunShore RAG M2: write the handoff note and commit it (local only).
# WHERE TO RUN: Mac (Terminal). Repo: ~/runshore-v2-containerd, branch work/containerd-runtime.
# WHAT IT DOES: writes docs/ai/retrieval/m2-handoff.md (docs only; no code), commits it with this script.
set -u
REPO="${REPO:-$HOME/runshore-v2-containerd}"
DOC="$REPO/docs/ai/retrieval/m2-handoff.md"
LOGDIR="$REPO/logs/rag"; LOG="$LOGDIR/m2-03-handoff.log"
SELF_DEST="$REPO/tools/rag-m2-03-handoff.sh"
say() { printf '\n=== %s ===\n' "$*"; }
run() { printf '$ %s\n' "$*"; eval "$@"; }
g()   { git -C "$REPO" "$@"; }
echo "RunShore RAG M2 - handoff note. Run on: Mac. Writes docs/ai/retrieval/m2-handoff.md, then commits (no push)."
[ -d "$REPO/.git" ] || { echo "ERROR: $REPO is not a git repo."; exit 1; }
[ "$(g rev-parse --abbrev-ref HEAD)" = "work/containerd-runtime" ] || { echo "ERROR: wrong branch."; exit 1; }
printf 'Continue? (Type y and Enter. Do not paste other commands while this waits.) '
read -r ans; [ "$ans" = "y" ] || { echo "Stopped. Nothing done."; exit 0; }
mkdir -p "$LOGDIR" "$REPO/docs/ai/retrieval" "$REPO/tools"
exec > >(tee "$LOG") 2>&1
SRC="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
if [ "$SRC" != "$SELF_DEST" ] && ! cmp -s "$SRC" "$SELF_DEST" 2>/dev/null; then cp "$SRC" "$SELF_DEST" && chmod +x "$SELF_DEST"; fi
STAGE="$(mktemp -d)"; trap 'rm -rf "$STAGE"' EXIT
say "1. Write the note"
cat > "$STAGE/doc.md" <<'DOCEOF'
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
DOCEOF
if grep -n -i -E 'AKIA[0-9A-Z]{12,}|BEGIN [A-Z ]*PRIVATE KEY|(password|secret|api[_-]?key)[[:space:]]*[:=]' "$STAGE/doc.md"; then echo "secret-like text found; nothing written"; exit 1; fi
if cmp -s "$STAGE/doc.md" "$DOC" 2>/dev/null; then echo "Note already up to date."; else run "cp '$STAGE/doc.md' '$DOC'"; fi
say "2. Commit (docs only, no code, no second prompt)"
TO=(); for p in docs/ai/retrieval/m2-handoff.md tools/rag-m2-03-handoff.sh; do [ -n "$(g status --porcelain -- "$p")" ] && TO+=("$p"); done
if [ "${#TO[@]}" -eq 0 ]; then echo "Nothing to commit."; else
  printf 'RAG M2: handoff note (state after step 2.2)\n' > "$STAGE/msg"
  run "git -C '$REPO' add -- ${TO[*]}"
  run "git -C '$REPO' -c user.name='RunShore' -c user.email='linick@runshore.co.uk' commit -F '$STAGE/msg' -- ${TO[*]}" || { g reset -q -- "${TO[@]}"; exit 1; }
  [ "$(g show --name-only --format= HEAD | sort)" = "$(printf '%s\n' "${TO[@]}" | sort)" ] && echo "OK: exactly ${#TO[@]} file(s)." || { echo "MISMATCH: undoing."; g reset --soft HEAD~1; exit 1; }
fi
run "git -C '$REPO' log -1 --format='%h %an <%ae> | %s'"
say "Done. Log: logs/rag/m2-03-handoff.log"
command -v pbcopy >/dev/null 2>&1 && pbcopy < "$LOG" && echo "(Output copied to clipboard - paste it into the chat.)"
exit 0
