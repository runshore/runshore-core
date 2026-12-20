#!/usr/bin/env bash
# rag-m1-02-harness.sh - RunShore RAG M1, step 2: retrieval evaluation harness + lexical baseline.
# WHERE TO RUN: Mac (Terminal). Repo: ~/runshore-v2-containerd, branch work/containerd-runtime.
# WHAT IT DOES:
#   1. Adds ONE new file: ui/backend/ai/retrieval_eval_test.go (a Go test; no app code changes,
#      Ask AI behaviour unchanged).
#   2. Runs gofmt, go vet, the whole ai test package and go build. If any fails, the new file is
#      removed (or the previous version restored from backup) - nothing is left half-done.
#   3. Runs the harness and writes the baseline report to docs/ai/rag/m1-lexical-baseline.md.
#   No git commit. No secrets printed (the report lists file names and scores only).
# Every command is printed with "$ " before it runs.

set -u
REPO="${REPO:-$HOME/runshore-v2-containerd}"
BACKEND="$REPO/ui/backend"
TARGET="$BACKEND/ai/retrieval_eval_test.go"
REPORT="$REPO/docs/ai/rag/m1-lexical-baseline.md"
LOGDIR="$REPO/logs/rag"
LOG="$LOGDIR/m1-02-harness.log"
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$LOGDIR/backups/$TS"
SELF_DEST="$REPO/tools/rag-m1-02-harness.sh"

say() { printf '\n=== %s ===\n' "$*"; }
run() { printf '$ %s\n' "$*"; eval "$@"; }

echo "RunShore RAG M1 - step 2: retrieval evaluation harness + lexical baseline"
echo "Run on: Mac. Repo: $REPO"
echo "Adds:   ui/backend/ai/retrieval_eval_test.go (new test file only)"
echo "Writes: docs/ai/rag/m1-lexical-baseline.md and logs/rag/m1-02-harness.log"
[ -d "$REPO/.git" ] || { echo "ERROR: $REPO is not a git repo. Nothing done."; exit 1; }
BRANCH="$(git -C "$REPO" rev-parse --abbrev-ref HEAD)"
[ "$BRANCH" = "work/containerd-runtime" ] || { echo "ERROR: on branch '$BRANCH', expected work/containerd-runtime. Nothing done."; exit 1; }
command -v go >/dev/null 2>&1 || { echo "ERROR: go not found on PATH. Nothing done."; exit 1; }
printf 'Continue? (Type y and Enter. Do not paste other commands while this waits.) '
read -r ans
[ "$ans" = "y" ] || { echo "Stopped. Nothing done."; exit 0; }

mkdir -p "$LOGDIR" "$REPO/tools"
exec > >(tee "$LOG") 2>&1

# Keep a copy of this script in tools/ (only if different).
SRC="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
if [ "$SRC" != "$SELF_DEST" ] && ! cmp -s "$SRC" "$SELF_DEST" 2>/dev/null; then
  cp "$SRC" "$SELF_DEST" && chmod +x "$SELF_DEST"
fi

NEW="$(mktemp)"
trap 'rm -f "$NEW"' EXIT
cat > "$NEW" <<'GOEOF'
package ai

// retrieval_eval_test.go - RunShore RAG M1 (ADR-003): offline retrieval
// evaluation harness and lexical baseline.
//
// For every retrieval case it calls searchKnowledge (the function behind the
// search_runbooks tool) against a temporary bundle built only from the files
// listed in knowledge/manifest.txt - the corpus Ask AI actually deploys. It
// reports hit@5 and mean reciprocal rank (MRR). No LLM, no network, no change
// to Ask AI behaviour. It measures; it does not fail because a score is low.
//
// Cases come from eval/cases.json (retrieval_expected=true) and, when present,
// eval/retrieval_cases.json. Each case is classed as:
//   scored        - at least one expected source is in the manifest
//   out_of_corpus - expected sources exist only outside the manifest
//   negative      - no expected source: the right outcome is "nothing relevant"
//
// Set RAG_EVAL_REPORT=<path> to also write the Markdown report to that path.

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"testing"
	"time"
)

type retrievalCase struct {
	ID              string   `json:"id"`
	Question        string   `json:"question"`
	ExpectedSources []string `json:"expected_sources"`
	Engine          string   `json:"engine,omitempty"`
	Tool            string   `json:"tool,omitempty"`
	Trap            string   `json:"trap,omitempty"`
	Origin          string   `json:"-"`
}

type retrievalOutcome struct {
	Case     retrievalCase
	Class    string
	Query    string
	InCorpus []string
	Rank     int // 1-based rank of the first expected source; 0 = not in top results
	Top      []knowledgeResult
}

const (
	retrievalClassScored      = "scored"
	retrievalClassOutOfCorpus = "out_of_corpus"
	retrievalClassNegative    = "negative"
)

func loadRetrievalCases(t *testing.T) []retrievalCase {
	t.Helper()
	var out []retrievalCase
	for _, c := range readEvaluationCases(t) {
		if c.RetrievalExpected {
			out = append(out, retrievalCase{ID: c.ID, Question: c.Question, ExpectedSources: c.ExpectedSources, Origin: "cases.json"})
		}
	}
	data, err := os.ReadFile(filepath.Join("eval", "retrieval_cases.json"))
	if errors.Is(err, os.ErrNotExist) {
		return out
	}
	if err != nil {
		t.Fatalf("read eval/retrieval_cases.json: %v", err)
	}
	var extra []retrievalCase
	if err := json.Unmarshal(data, &extra); err != nil {
		t.Fatalf("parse eval/retrieval_cases.json: %v", err)
	}
	for _, c := range extra {
		c.Origin = "retrieval_cases.json"
		out = append(out, c)
	}
	return out
}

func readManifest(t *testing.T, repoRoot string) []string {
	t.Helper()
	data, err := os.ReadFile(filepath.Join(repoRoot, "knowledge", "manifest.txt"))
	if err != nil {
		t.Fatalf("read knowledge/manifest.txt: %v", err)
	}
	var entries []string
	for _, line := range strings.Split(string(data), "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		entries = append(entries, line)
	}
	return entries
}

// buildManifestBundle copies each manifest entry into a temporary directory
// with the same relative layout as the deployed bundle and returns its docs/
// root plus any entries that could not be read.
func buildManifestBundle(t *testing.T, repoRoot string, entries []string) (string, []string) {
	t.Helper()
	bundle := t.TempDir()
	var missing []string
	for _, entry := range entries {
		if filepath.IsAbs(entry) || strings.Contains(entry, "..") {
			t.Fatalf("manifest entry %q is outside the repository", entry)
		}
		data, err := os.ReadFile(filepath.Join(repoRoot, filepath.FromSlash(entry)))
		if err != nil {
			missing = append(missing, entry)
			continue
		}
		dst := filepath.Join(bundle, filepath.FromSlash(entry))
		if err := os.MkdirAll(filepath.Dir(dst), 0o700); err != nil {
			t.Fatalf("create bundle folder: %v", err)
		}
		if err := os.WriteFile(dst, data, 0o600); err != nil {
			t.Fatalf("write bundle file: %v", err)
		}
	}
	docRoot := filepath.Join(bundle, "docs")
	if err := os.MkdirAll(docRoot, 0o700); err != nil {
		t.Fatalf("create bundle docs folder: %v", err)
	}
	return docRoot, missing
}

// boundedQuery keeps a question within the search_runbooks query limit
// (tools.go rejects more than maxQueryChars bytes), cutting at the last whole
// word so no term is split.
func boundedQuery(q string) string {
	q = strings.TrimSpace(q)
	if len(q) <= maxQueryChars {
		return q
	}
	cut := q[:maxQueryChars]
	if i := strings.LastIndex(cut, " "); i > 0 {
		cut = cut[:i]
	}
	return strings.TrimSpace(cut)
}

func evaluateRetrievalCase(docRoot string, inManifest map[string]bool, c retrievalCase) retrievalOutcome {
	o := retrievalOutcome{Case: c, Query: boundedQuery(c.Question)}
	for _, s := range c.ExpectedSources {
		if inManifest[s] {
			o.InCorpus = append(o.InCorpus, s)
		}
	}
	switch {
	case len(c.ExpectedSources) == 0:
		o.Class = retrievalClassNegative
	case len(o.InCorpus) == 0:
		o.Class = retrievalClassOutOfCorpus
	default:
		o.Class = retrievalClassScored
	}
	o.Top, _, _ = searchKnowledge(docRoot, o.Query)
	want := make(map[string]bool, len(o.InCorpus))
	for _, s := range o.InCorpus {
		want[s] = true
	}
	for i, r := range o.Top {
		if want[r.File] {
			o.Rank = i + 1
			break
		}
	}
	return o
}

func TestRetrievalEvaluationLexicalBaseline(t *testing.T) {
	// Search only the temporary manifest bundle, never a developer override.
	t.Setenv("DBPLAT_PATCH_SCRIPTS_DIR", "")
	t.Setenv("RUNSHORE_KNOWLEDGE_DIR", "")

	repoRoot := filepath.Clean(filepath.Join("..", "..", ".."))
	entries := readManifest(t, repoRoot)
	docRoot, missing := buildManifestBundle(t, repoRoot, entries)
	inManifest := make(map[string]bool, len(entries))
	for _, e := range entries {
		inManifest[e] = true
	}

	cases := loadRetrievalCases(t)
	if len(cases) == 0 {
		t.Fatal("no retrieval cases found")
	}
	outcomes := make([]retrievalOutcome, 0, len(cases))
	for _, c := range cases {
		outcomes = append(outcomes, evaluateRetrievalCase(docRoot, inManifest, c))
	}

	report := renderRetrievalReport(outcomes, len(entries), missing)
	t.Log("\n" + report)
	if path := strings.TrimSpace(os.Getenv("RAG_EVAL_REPORT")); path != "" {
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			t.Fatalf("create report folder: %v", err)
		}
		if err := os.WriteFile(path, []byte(report), 0o644); err != nil {
			t.Fatalf("write report: %v", err)
		}
	}

	scored := 0
	for _, o := range outcomes {
		if o.Class == retrievalClassScored {
			scored++
		}
	}
	if scored == 0 {
		t.Fatal("no retrieval case has an expected source inside knowledge/manifest.txt")
	}
}

func renderRetrievalReport(outcomes []retrievalOutcome, manifestEntries int, missing []string) string {
	var scored, hits, outOfCorpus, negative int
	var rrSum float64
	for _, o := range outcomes {
		switch o.Class {
		case retrievalClassScored:
			scored++
			if o.Rank > 0 {
				hits++
				rrSum += 1 / float64(o.Rank)
			}
		case retrievalClassOutOfCorpus:
			outOfCorpus++
		case retrievalClassNegative:
			negative++
		}
	}
	var b strings.Builder
	fmt.Fprintf(&b, "# RunShore RAG M1 - lexical retrieval baseline\n\n")
	fmt.Fprintf(&b, "- Generated: %s\n", time.Now().UTC().Format("2006-01-02 15:04 UTC"))
	fmt.Fprintf(&b, "- Retriever: searchKnowledge (search_runbooks), lexical term match, top %d\n", maxDocResults)
	fmt.Fprintf(&b, "- Corpus: knowledge/manifest.txt, %d entries, %d unreadable\n", manifestEntries, len(missing))
	fmt.Fprintf(&b, "- Query: case question, cut at the last whole word within %d characters (search_runbooks limit)\n\n", maxQueryChars)
	fmt.Fprintf(&b, "## Summary\n\n| Metric | Value |\n|---|---|\n")
	fmt.Fprintf(&b, "| Retrieval cases | %d |\n", len(outcomes))
	fmt.Fprintf(&b, "| Scored (expected source in corpus) | %d |\n", scored)
	if scored > 0 {
		fmt.Fprintf(&b, "| hit@%d | %d/%d (%.1f%%) |\n", maxDocResults, hits, scored, 100*float64(hits)/float64(scored))
		fmt.Fprintf(&b, "| MRR | %.3f |\n", rrSum/float64(scored))
	}
	fmt.Fprintf(&b, "| Out of corpus (not scored) | %d |\n", outOfCorpus)
	fmt.Fprintf(&b, "| Negative (expect nothing relevant) | %d |\n\n", negative)

	fmt.Fprintf(&b, "## Per case\n\n| Case | Class | Rank | RR | Expected (in corpus) | Top results (file#line:score) |\n|---|---|---|---|---|---|\n")
	sorted := append([]retrievalOutcome(nil), outcomes...)
	order := map[string]int{retrievalClassScored: 0, retrievalClassOutOfCorpus: 1, retrievalClassNegative: 2}
	sort.SliceStable(sorted, func(i, j int) bool { return order[sorted[i].Class] < order[sorted[j].Class] })
	for _, o := range sorted {
		rank, rr := "-", "-"
		if o.Class == retrievalClassScored {
			rank, rr = "miss", "0"
			if o.Rank > 0 {
				rank, rr = fmt.Sprint(o.Rank), fmt.Sprintf("%.2f", 1/float64(o.Rank))
			}
		}
		expected := strings.Join(o.InCorpus, "<br>")
		if expected == "" {
			expected = "(none in corpus)"
		}
		var top []string
		for _, r := range o.Top {
			top = append(top, fmt.Sprintf("%s#L%d:%d", r.File, r.LineStart, r.Score))
		}
		topText := strings.Join(top, "<br>")
		if topText == "" {
			topText = "(no results)"
		}
		fmt.Fprintf(&b, "| %s | %s | %s | %s | %s | %s |\n", o.Case.ID, o.Class, rank, rr, expected, topText)
	}
	if len(missing) > 0 {
		fmt.Fprintf(&b, "\n## Manifest entries not readable\n\n")
		for _, m := range missing {
			fmt.Fprintf(&b, "- %s\n", m)
		}
	}
	return b.String()
}
GOEOF

say "1. Install the test file (back up first if one already exists)"
CREATED=0
if [ -f "$TARGET" ] && cmp -s "$NEW" "$TARGET"; then
  echo "Already in place and identical - nothing to change."
else
  if [ -f "$TARGET" ]; then
    run "mkdir -p '$BACKUP_DIR' && cp -p '$TARGET' '$BACKUP_DIR/'"
  else
    CREATED=1
  fi
  run "cp '$NEW' '$TARGET'"
fi
if [ -f "$REPORT" ]; then run "mkdir -p '$BACKUP_DIR' && cp -p '$REPORT' '$BACKUP_DIR/'"; fi

rollback() {
  say "FAILED at: $1 - rolling back"
  if [ "$CREATED" = 1 ]; then
    run "rm -f '$TARGET'"
  elif [ -f "$BACKUP_DIR/retrieval_eval_test.go" ]; then
    run "cp -p '$BACKUP_DIR/retrieval_eval_test.go' '$TARGET'"
  fi
  if [ -f "$BACKUP_DIR/m1-lexical-baseline.md" ]; then
    run "cp -p '$BACKUP_DIR/m1-lexical-baseline.md' '$REPORT'"
  fi
  echo "Rolled back. Log: $LOG"
  command -v pbcopy >/dev/null 2>&1 && pbcopy < "$LOG" && echo "(Output copied to clipboard - paste it into the chat.)"
  exit 1
}

say "2. gofmt - formatting must be clean (no file names printed = clean)"
printf '$ %s\n' "cd '$BACKEND' && gofmt -l ai/retrieval_eval_test.go"
OUT="$(cd "$BACKEND" && gofmt -l ai/retrieval_eval_test.go 2>&1)"; RC=$?
[ -n "$OUT" ] && echo "$OUT"
{ [ $RC -eq 0 ] && [ -z "$OUT" ]; } || rollback "gofmt"

say "3. go vet - static checks on the ai package"
run "cd '$BACKEND' && go vet ./ai/" || rollback "go vet"

say "4. go test - the WHOLE ai package (existing tests must still pass)"
run "cd '$BACKEND' && go test -count=1 ./ai/" || rollback "go test"

say "5. go build - the backend still builds"
run "cd '$BACKEND' && go build ./..." || rollback "go build"

say "6. Run the harness and write the baseline report"
run "mkdir -p '$(dirname "$REPORT")'"
run "cd '$BACKEND' && RAG_EVAL_REPORT='$REPORT' go test -count=1 -run TestRetrievalEvaluationLexicalBaseline ./ai/" || rollback "harness run"
run "cat '$REPORT'"

say "7. Tidy: remove the temporary copy Claude packed for its own test run (git-ignored)"
if [ -d "$LOGDIR/.stage" ]; then run "rm -rf '$LOGDIR/.stage'"; else echo "Nothing to tidy."; fi

say "8. What changed in git (names only; nothing committed)"
run "cd '$REPO' && git status --short -- ui/backend/ai/retrieval_eval_test.go docs/ai/rag/"

say "Done. Baseline: docs/ai/rag/m1-lexical-baseline.md  Log: logs/rag/m1-02-harness.log"
command -v pbcopy >/dev/null 2>&1 && pbcopy < "$LOG" && echo "(Output copied to clipboard - paste it into the chat.)"
exit 0
