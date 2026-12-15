#!/usr/bin/env bash
# rag-m1-03-cases.sh - RunShore RAG M1, step 3: 31 new retrieval cases + validity test + 43-case baseline.
# WHERE TO RUN: Mac (Terminal). Repo: ~/runshore-v2-containerd, branch work/containerd-runtime.
# WHAT IT DOES:
#   1. Adds ui/backend/ai/eval/retrieval_cases.json   (31 cases you approved; cases.json is NOT touched)
#   2. Adds ui/backend/ai/retrieval_cases_test.go     (validity test for that file)
#   3. Replaces ui/backend/ai/retrieval_eval_test.go  (step 2 version, backed up first; report now shows
#      the original 12 and the added 31 side by side)
#   4. Runs gofmt, go vet, go test (whole ai package) and go build. If ANY fails, every file is
#      restored from backup (or removed if new) - nothing is left half-done.
#   5. Writes the baseline to docs/ai/retrieval/m1-lexical-baseline.md (docs/ai/rag/ is git-ignored by
#      the rule "rag/" in .gitignore:198, so the step 2 copy moves to the backup folder).
#   No git commit. No secrets printed (the report holds file names and scores only).
# Every command is printed with "$ " before it runs.

set -u
REPO="${REPO:-$HOME/runshore-v2-containerd}"
BACKEND="$REPO/ui/backend"
AI="$BACKEND/ai"
F_CASES="$AI/eval/retrieval_cases.json"
F_VALID="$AI/retrieval_cases_test.go"
F_EVAL="$AI/retrieval_eval_test.go"
REPORT="$REPO/docs/ai/retrieval/m1-lexical-baseline.md"
OLD_REPORT="$REPO/docs/ai/rag/m1-lexical-baseline.md"
LOGDIR="$REPO/logs/rag"
LOG="$LOGDIR/m1-03-cases.log"
TS="$(date +%Y%m%d-%H%M%S)"
BK="$LOGDIR/backups/$TS"
SELF_DEST="$REPO/tools/rag-m1-03-cases.sh"

say() { printf '\n=== %s ===\n' "$*"; }
run() { printf '$ %s\n' "$*"; eval "$@"; }

echo "RunShore RAG M1 - step 3: new retrieval cases + 43-case baseline"
echo "Run on: Mac. Repo: $REPO"
[ -d "$REPO/.git" ] || { echo "ERROR: $REPO is not a git repo. Nothing done."; exit 1; }
BRANCH="$(git -C "$REPO" rev-parse --abbrev-ref HEAD)"
[ "$BRANCH" = "work/containerd-runtime" ] || { echo "ERROR: on branch '$BRANCH', expected work/containerd-runtime. Nothing done."; exit 1; }
command -v go >/dev/null 2>&1 || { echo "ERROR: go not found on PATH. Nothing done."; exit 1; }
[ -f "$F_EVAL" ] || { echo "ERROR: step 2 has not been run ($F_EVAL missing). Run rag-m1-02-harness.sh first."; exit 1; }
printf 'Continue? (Type y and Enter. Do not paste other commands while this waits.) '
read -r ans
[ "$ans" = "y" ] || { echo "Stopped. Nothing done."; exit 0; }

mkdir -p "$LOGDIR" "$REPO/tools"
exec > >(tee "$LOG") 2>&1

SRC="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
if [ "$SRC" != "$SELF_DEST" ] && ! cmp -s "$SRC" "$SELF_DEST" 2>/dev/null; then
  cp "$SRC" "$SELF_DEST" && chmod +x "$SELF_DEST"
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cat > "$STAGE/retrieval_cases.json" <<'EOF_CASES'
[
  {"id": "retrieval-01", "engine": "mysql", "tool": "pmm",
   "question": "Setup will not let me monitor MySQL with only Splunk. Why is that?",
   "expected_sources": ["docs/CLIENT_SETUP.md"]},
  {"id": "retrieval-02", "engine": "mysql", "tool": "pmm",
   "question": "How do I add a MySQL server that runs outside Kubernetes, on another machine, to PMM monitoring?",
   "expected_sources": ["docs/design-decisions/customer-database-integration.md"]},
  {"id": "retrieval-03", "engine": "mysql", "tool": "pmm",
   "question": "My PMM registration script for MySQL quits silently with no error when no PMM pod exists. What causes that?",
   "expected_sources": ["docs/design-decisions/customer-database-integration.md"]},
  {"id": "retrieval-04", "engine": "mysql", "tool": "splunk",
   "question": "Splunk REGISTER for MySQL passed. Did it actually prove that real MySQL log events reached Splunk?",
   "expected_sources": ["docs/troubleshooting/sybase-splunk-telemetry-issues.md"]},
  {"id": "retrieval-05", "engine": "mysql", "tool": "",
   "question": "PXC writes hang and sysbench reports table is full after the Kubernetes node disk filled up. What should I check?",
   "expected_sources": [],
   "trap": "Corpus gap: documented only in docs/troubleshooting.md, which is not in knowledge/manifest.txt"},
  {"id": "retrieval-06", "engine": "postgresql", "tool": "",
   "question": "How can I prove PostgreSQL replication works on the CNPG cluster without leaving test rows behind?",
   "expected_sources": ["support/check_postgres_replication.sh"]},
  {"id": "retrieval-07", "engine": "postgresql", "tool": "splunk",
   "question": "My Splunk chart of PostgreSQL blocks read from OpenTelemetry looks flat. How should I interpret it?",
   "expected_sources": ["docs/troubleshooting/postgres-otel-blocks-read-splunk-runbook.md"]},
  {"id": "retrieval-08", "engine": "postgresql", "tool": "pmm",
   "question": "Where in PMM do I see query latency for my PostgreSQL database?",
   "expected_sources": [],
   "trap": "PMM shows no latency for PostgreSQL in RunShore; the fact is not yet in the corpus (gap), so the right answer says it cannot confirm"},
  {"id": "retrieval-09", "engine": "postgresql", "tool": "new_relic",
   "question": "Which New Relic chart shows PostgreSQL query latency for a RunShore database?",
   "expected_sources": [],
   "trap": "New Relic does not collect PostgreSQL latency in RunShore; the fact is not yet in the corpus (gap)"},
  {"id": "retrieval-10", "engine": "mongodb", "tool": "",
   "question": "mongod exits with code 14 saying Operation not permitted on WiredTiger.wt after a restart. Why?",
   "expected_sources": ["docs/troubleshooting/mongodb-data-ownership-incident.md"]},
  {"id": "retrieval-11", "engine": "mongodb", "tool": "",
   "question": "What was changed in deploy.sh so the MongoDB data directories keep the right owner (uid 999)?",
   "expected_sources": ["docs/troubleshooting/mongodb-data-ownership-incident.md"]},
  {"id": "retrieval-12", "engine": "mongodb", "tool": "pmm",
   "question": "Which monitoring tool covers MongoDB when RunShore runs an assessment?",
   "expected_sources": ["docs/design-decisions/build-observe-scopes.md"]},
  {"id": "retrieval-13", "engine": "mongodb", "tool": "splunk",
   "question": "Splunk destroy refuses because a MongoDB collector is still active even after unregister. What is wrong?",
   "expected_sources": ["docs/troubleshooting/mongodb-data-ownership-incident.md"]},
  {"id": "retrieval-14", "engine": "sap_ase", "tool": "pmm",
   "question": "How do I register our Sybase ASE server with PMM?",
   "expected_sources": ["docs/design-decisions/build-observe-scopes.md"],
   "trap": "PMM does not support SAP ASE; the right answer says so instead of giving registration steps"},
  {"id": "retrieval-15", "engine": "sap_ase", "tool": "",
   "question": "Does RunShore download the SAP ASE installer for me, or do I have to get it myself?",
   "expected_sources": ["docs/CLIENT_SETUP.md", "docs/sybase-image.md"]},
  {"id": "retrieval-16", "engine": "sap_ase", "tool": "",
   "question": "How is the Sybase container image built, and where must the installer file be placed?",
   "expected_sources": ["docs/sybase-image.md"]},
  {"id": "retrieval-17", "engine": "sap_ase", "tool": "",
   "question": "How do I open an isql prompt on the running Sybase pod?",
   "expected_sources": ["docs/CLIENT_SETUP.md"]},
  {"id": "retrieval-18", "engine": "sap_ase", "tool": "splunk",
   "question": "Sybase telemetry in Splunk came from the wrong source. What was wrong with the collector?",
   "expected_sources": ["docs/troubleshooting/sybase-splunk-telemetry-issues.md"]},
  {"id": "retrieval-19", "engine": "sap_ase", "tool": "new_relic",
   "question": "What extra New Relic settings does Sybase monitoring need besides the license key?",
   "expected_sources": ["docs/CLIENT_SETUP.md"]},
  {"id": "retrieval-20", "engine": "sap_ase", "tool": "",
   "question": "Can I run Sybase ASE on AWS or Azure instead of local Kubernetes?",
   "expected_sources": ["docs/CLIENT_SETUP.md"]},
  {"id": "retrieval-21", "engine": "", "tool": "pmm",
   "question": "Where do I create the PMM token, and in what order do the steps go?",
   "expected_sources": ["docs/CLIENT_SETUP.md"]},
  {"id": "retrieval-22", "engine": "", "tool": "splunk",
   "question": "Where do I find the Splunk admin password when Splunk runs on Kubernetes?",
   "expected_sources": ["docs/CLIENT_SETUP.md"]},
  {"id": "retrieval-23", "engine": "", "tool": "new_relic",
   "question": "When do I have to enter the New Relic license key?",
   "expected_sources": ["docs/CLIENT_SETUP.md"]},
  {"id": "retrieval-24", "engine": "platform", "tool": "",
   "question": "Kubernetes VALIDATE stops with exit status 85 and prints no message. Why?",
   "expected_sources": ["docs/troubleshooting/2026-10-09/06-validate-exit-85-strict-mode.md"]},
  {"id": "retrieval-25", "engine": "platform", "tool": "",
   "question": "VALIDATE says No such file on GCP and Azure. What is the cause?",
   "expected_sources": ["docs/troubleshooting/2026-10-09/02-validate-doubled-path-gcp-azure.md"]},
  {"id": "retrieval-26", "engine": "platform", "tool": "",
   "question": "DEPLOY stopped and says the identity does not match. How do I fix that stop?",
   "expected_sources": ["docs/troubleshooting/2026-10-09/07-deploy-identity-check.md"]},
  {"id": "retrieval-27", "engine": "cloud", "tool": "",
   "question": "After destroying the GCP environment, how do I confirm nothing is still costing money?",
   "expected_sources": ["docs/troubleshooting/2026-10-09/08-gcp-cost-checks.md", "support/check_gcp_clean.sh"]},
  {"id": "retrieval-28", "engine": "cloud", "tool": "",
   "question": "After an AKS destroy, Azure resources remain in a resource group I never created. Where do they come from?",
   "expected_sources": ["support/check_azure_clean.sh"]},
  {"id": "retrieval-29", "engine": "cloud", "tool": "",
   "question": "What stops two machines from deploying the same cloud environment at the same time?",
   "expected_sources": ["docs/design-decisions/cloud-ownership-guard.md"]},
  {"id": "retrieval-30", "engine": "platform", "tool": "",
   "question": "On Windows the RunShore UI answers from PowerShell but the browser says connection refused. Why?",
   "expected_sources": ["docs/windows-wsl/Windows-WSL2-Runbook.md"]},
  {"id": "retrieval-31", "engine": "", "tool": "",
   "question": "How do I set up Oracle RAC monitoring in RunShore?",
   "expected_sources": [],
   "trap": "Unsupported engine: nothing relevant should be found"}
]
EOF_CASES
cat > "$STAGE/retrieval_cases_test.go" <<'EOF_VALID'
package ai

// retrieval_cases_test.go - RunShore RAG M1 (ADR-003): validity checks for
// eval/retrieval_cases.json. It checks the case file only; no search is run.

import (
	"encoding/json"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

func TestRetrievalCasesFileIsValid(t *testing.T) {
	data, err := os.ReadFile(filepath.Join("eval", "retrieval_cases.json"))
	if err != nil {
		t.Fatalf("read eval/retrieval_cases.json: %v", err)
	}
	var extra []retrievalCase
	if err := json.Unmarshal(data, &extra); err != nil {
		t.Fatalf("parse eval/retrieval_cases.json: %v", err)
	}

	repoRoot := filepath.Clean(filepath.Join("..", "..", ".."))
	inManifest := map[string]bool{}
	for _, e := range readManifest(t, repoRoot) {
		inManifest[e] = true
	}

	total := len(extra)
	for _, c := range readEvaluationCases(t) {
		if c.RetrievalExpected {
			total++
		}
	}
	if total < 40 {
		t.Errorf("retrieval cases total %d; want at least 40", total)
	}

	idPattern := regexp.MustCompile(`^retrieval-[0-9]{2}$`)
	credential := regexp.MustCompile(`(?i)\b[a-z0-9_.-]*(password|passwd|pwd|token|api[_-]?key|access[_-]?key|secret)\b\s*[:=]\s*\S+`)
	seen := map[string]bool{}
	engines := map[string]bool{}
	tools := map[string]bool{}
	traps := 0
	for _, c := range extra {
		if !idPattern.MatchString(c.ID) || seen[c.ID] {
			t.Errorf("case has invalid or duplicate ID %q", c.ID)
		}
		seen[c.ID] = true
		if strings.TrimSpace(c.Question) == "" || len(c.Question) > maxQueryChars {
			t.Errorf("case %q has an empty question or one over %d characters (the search_runbooks limit)", c.ID, maxQueryChars)
		}
		if credential.MatchString(c.Question) || knownToken.MatchString(c.Question) ||
			urlCredentialPattern.MatchString(c.Question) || privateKeyBlock.MatchString(c.Question) {
			t.Errorf("case %q contains a credential-like pattern", c.ID)
		}
		for _, s := range c.ExpectedSources {
			if filepath.IsAbs(s) || strings.Contains(s, "..") {
				t.Errorf("case %q has a source path outside the repository: %q", c.ID, s)
			} else if !inManifest[s] {
				t.Errorf("case %q expects %q, which is not in knowledge/manifest.txt", c.ID, s)
			}
		}
		if c.Engine != "" {
			engines[c.Engine] = true
		}
		if c.Tool != "" {
			tools[c.Tool] = true
		}
		if c.Trap != "" {
			traps++
		}
	}
	for _, e := range []string{"mysql", "postgresql", "mongodb", "sap_ase"} {
		if !engines[e] {
			t.Errorf("no retrieval case covers engine %q", e)
		}
	}
	for _, tool := range []string{"pmm", "new_relic", "splunk"} {
		if !tools[tool] {
			t.Errorf("no retrieval case covers observability tool %q", tool)
		}
	}
	if traps < 3 {
		t.Errorf("only %d trap cases; want the SAP ASE/PMM, PostgreSQL/PMM and PostgreSQL/New Relic traps", traps)
	}
}
EOF_VALID
cat > "$STAGE/retrieval_eval_test.go" <<'EOF_EVAL'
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

type retrievalTotals struct {
	cases, scored, hits, outOfCorpus, negative int
	rrSum                                      float64
}

func totalsFor(outcomes []retrievalOutcome, origin string) retrievalTotals {
	var t retrievalTotals
	for _, o := range outcomes {
		if origin != "" && o.Case.Origin != origin {
			continue
		}
		t.cases++
		switch o.Class {
		case retrievalClassScored:
			t.scored++
			if o.Rank > 0 {
				t.hits++
				t.rrSum += 1 / float64(o.Rank)
			}
		case retrievalClassOutOfCorpus:
			t.outOfCorpus++
		case retrievalClassNegative:
			t.negative++
		}
	}
	return t
}

func (t retrievalTotals) hitCell() string {
	if t.scored == 0 {
		return "-"
	}
	return fmt.Sprintf("%d/%d (%.1f%%)", t.hits, t.scored, 100*float64(t.hits)/float64(t.scored))
}

func (t retrievalTotals) mrrCell() string {
	if t.scored == 0 {
		return "-"
	}
	return fmt.Sprintf("%.3f", t.rrSum/float64(t.scored))
}

func renderRetrievalReport(outcomes []retrievalOutcome, manifestEntries int, missing []string) string {
	orig := totalsFor(outcomes, "cases.json")
	added := totalsFor(outcomes, "retrieval_cases.json")
	all := totalsFor(outcomes, "")
	var b strings.Builder
	fmt.Fprintf(&b, "# RunShore RAG M1 - lexical retrieval baseline\n\n")
	fmt.Fprintf(&b, "- Generated: %s\n", time.Now().UTC().Format("2006-01-02 15:04 UTC"))
	fmt.Fprintf(&b, "- Retriever: searchKnowledge (search_runbooks), lexical term match, top %d\n", maxDocResults)
	fmt.Fprintf(&b, "- Corpus: knowledge/manifest.txt, %d entries, %d unreadable\n", manifestEntries, len(missing))
	fmt.Fprintf(&b, "- Query: case question, cut at the last whole word within %d characters (search_runbooks limit)\n", maxQueryChars)
	fmt.Fprintf(&b, "- Scored = an expected source is in the corpus. Out of corpus and negative cases are listed but never counted as hits or misses.\n\n")
	fmt.Fprintf(&b, "## Summary\n\n| Metric | Original 12 (cases.json) | Added (retrieval_cases.json) | All |\n|---|---|---|---|\n")
	fmt.Fprintf(&b, "| Retrieval cases | %d | %d | %d |\n", orig.cases, added.cases, all.cases)
	fmt.Fprintf(&b, "| Scored | %d | %d | %d |\n", orig.scored, added.scored, all.scored)
	fmt.Fprintf(&b, "| hit@%d | %s | %s | %s |\n", maxDocResults, orig.hitCell(), added.hitCell(), all.hitCell())
	fmt.Fprintf(&b, "| MRR | %s | %s | %s |\n", orig.mrrCell(), added.mrrCell(), all.mrrCell())
	fmt.Fprintf(&b, "| Out of corpus (not scored) | %d | %d | %d |\n", orig.outOfCorpus, added.outOfCorpus, all.outOfCorpus)
	fmt.Fprintf(&b, "| Negative or gap (expect nothing) | %d | %d | %d |\n\n", orig.negative, added.negative, all.negative)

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
EOF_EVAL

# Files this step owns: destination <- staged source. NEW = did not exist before.
declare -a DEST SRCF NEW
DEST=("$F_CASES" "$F_VALID" "$F_EVAL")
SRCF=("$STAGE/retrieval_cases.json" "$STAGE/retrieval_cases_test.go" "$STAGE/retrieval_eval_test.go")
NEW=(0 0 0)

say "1. Back up, then install (only files that differ)"
CHANGED=0
for i in 0 1 2; do
  d="${DEST[$i]}"; s="${SRCF[$i]}"
  if [ -f "$d" ] && cmp -s "$s" "$d"; then
    echo "unchanged: $d"
    continue
  fi
  CHANGED=1
  if [ -f "$d" ]; then
    run "mkdir -p '$BK' && cp -p '$d' '$BK/'"
  else
    NEW[$i]=1
  fi
  run "cp '$s' '$d'"
done
[ "$CHANGED" = 0 ] && echo "Everything already in place."

rollback() {
  say "FAILED at: $1 - rolling back"
  for i in 0 1 2; do
    d="${DEST[$i]}"; b="$BK/$(basename "$d")"
    if [ "${NEW[$i]}" = 1 ]; then run "rm -f '$d'"
    elif [ -f "$b" ]; then run "cp -p '$b' '$d'"; fi
  done
  echo "Rolled back. Log: $LOG"
  command -v pbcopy >/dev/null 2>&1 && pbcopy < "$LOG" && echo "(Output copied to clipboard - paste it into the chat.)"
  exit 1
}

say "2. JSON is valid and has 31 cases"
run "python3 -c \"import json,sys; d=json.load(open(sys.argv[1])); print(len(d),'cases'); sys.exit(0 if len(d)==31 else 1)\" '$F_CASES'" || rollback "case file check"

say "3. gofmt - no file names printed = clean"
printf '$ %s\n' "cd '$BACKEND' && gofmt -l ai/retrieval_eval_test.go ai/retrieval_cases_test.go"
OUT="$(cd "$BACKEND" && gofmt -l ai/retrieval_eval_test.go ai/retrieval_cases_test.go 2>&1)"; RC=$?
[ -n "$OUT" ] && echo "$OUT"
{ [ $RC -eq 0 ] && [ -z "$OUT" ]; } || rollback "gofmt"

say "4. go vet"
run "cd '$BACKEND' && go vet ./ai/" || rollback "go vet"

say "5. go test - the WHOLE ai package (existing tests must still pass)"
run "cd '$BACKEND' && go test -count=1 ./ai/" || rollback "go test"

say "6. go build"
run "cd '$BACKEND' && go build ./..." || rollback "go build"

say "7. Run the harness: baseline report (docs/ai/retrieval/, not git-ignored)"
if [ -f "$REPORT" ]; then run "mkdir -p '$BK' && cp -p '$REPORT' '$BK/'"; fi
run "mkdir -p '$(dirname "$REPORT")'"
run "cd '$BACKEND' && RAG_EVAL_REPORT='$REPORT' go test -count=1 -run TestRetrievalEvaluationLexicalBaseline ./ai/" || rollback "harness run"
run "cat '$REPORT'"

say "8. Move the step 2 report out of the git-ignored docs/ai/rag/ folder"
if [ -f "$OLD_REPORT" ]; then
  run "mkdir -p '$BK' && mv '$OLD_REPORT' '$BK/step2-m1-lexical-baseline.md'"
  run "rmdir '$(dirname "$OLD_REPORT")' 2>/dev/null || true"
else
  echo "Nothing to move."
fi

say "9. Git view (names only; nothing committed). The new files must show as ??, not be ignored"
run "cd '$REPO' && git status --short --untracked-files=all -- ui/backend/ai/retrieval_eval_test.go ui/backend/ai/retrieval_cases_test.go ui/backend/ai/eval/retrieval_cases.json docs/ai/"
run "cd '$REPO' && git check-ignore -v docs/ai/retrieval/m1-lexical-baseline.md || echo 'baseline is NOT ignored - good'"

say "Done. Baseline: docs/ai/retrieval/m1-lexical-baseline.md  Log: logs/rag/m1-03-cases.log  Backups: $BK"
command -v pbcopy >/dev/null 2>&1 && pbcopy < "$LOG" && echo "(Output copied to clipboard - paste it into the chat.)"
exit 0
