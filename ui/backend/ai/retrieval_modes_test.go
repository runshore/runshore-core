package ai

// retrieval_modes_test.go - RunShore 2 r5 phase 8d: measure keyword, vector and hybrid
// retrieval side by side on the shipped corpus, with the REAL embedding model.
//
// It does nothing unless RAG_EVAL_MODES=1, because it needs a running TEI and an index
// built from the same corpus (scripts/release/build_rag_index.sh). It measures; it never
// fails because a score is low. It only fails if the setup is wrong (no index, service
// down, index not matching the model), so a bad run cannot be mistaken for a result.
//
//   RAG_EVAL_MODES=1 RAG_INDEX_PATH=<index> RAG_QUERY_EMBED_URL=http://127.0.0.1:18080 \
//   RAG_EVAL_MODES_REPORT=<path.md> go test ./ai/ -run TestRetrievalModesMeasurement -v
//
// The three modes use the same code Ask AI uses: searchKnowledge (keyword), the vector
// index through ragRuntime (vector), and hybridSearchResults (reciprocal rank fusion).

import (
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"testing"
)

type modeRank struct {
	rank int // 1-based rank of the first expected in-corpus source in the top results; 0 = not found
	top1 string
}

func firstRank(files []string, want map[string]bool) int {
	for i, f := range files {
		if want[normalizedKnowledgePath(f)] {
			return i + 1
		}
	}
	return 0
}

func TestRetrievalModesMeasurement(t *testing.T) {
	if os.Getenv("RAG_EVAL_MODES") != "1" {
		t.Skip("set RAG_EVAL_MODES=1 (needs TEI and a matching index) to run the three-mode measurement")
	}
	t.Setenv("DBPLAT_PATCH_SCRIPTS_DIR", "")
	t.Setenv("RUNSHORE_KNOWLEDGE_DIR", "")
	t.Setenv("RAG_RETRIEVAL_MODE", "")

	repoRoot := filepath.Clean(filepath.Join("..", "..", ".."))
	entries := readManifest(t, repoRoot)
	docRoot, missing := buildManifestBundle(t, repoRoot, entries)
	if len(missing) > 0 {
		t.Fatalf("manifest entries missing from the bundle: %v", missing)
	}
	inManifest := make(map[string]bool, len(entries))
	for _, e := range entries {
		inManifest[normalizedKnowledgePath(e)] = true
	}

	rt := newRAGRuntime()
	idx, err := rt.loadIndex()
	if err != nil {
		t.Fatalf("setup: the index cannot be loaded (%v). Build it with scripts/release/build_rag_index.sh and set RAG_INDEX_PATH", err)
	}
	if _, err := rt.getEmbedder(idx); err != nil {
		t.Fatalf("setup: the embedding service does not match the index or is not answering: %v", err)
	}

	cases := loadRetrievalCases(t)
	type row struct {
		c             retrievalCase
		class         string
		lex, vec, hyb modeRank
		weak          bool
		agree         bool
		vecTopScore   float64
	}
	var rows []row
	for _, c := range cases {
		query := boundedQuery(c.Question)
		want := map[string]bool{}
		for _, s := range c.ExpectedSources {
			if inManifest[normalizedKnowledgePath(s)] {
				want[normalizedKnowledgePath(s)] = true
			}
		}
		class := retrievalClassScored
		switch {
		case len(c.ExpectedSources) == 0:
			class = retrievalClassNegative
		case len(want) == 0:
			class = retrievalClassOutOfCorpus
		}
		lexical, _, _ := searchKnowledge(docRoot, query)
		vector, verr := rt.vectorSearchForDatabase(query, "", ragVectorCandidates)
		if verr != nil {
			t.Fatalf("setup: vector search failed for %s: %v", c.ID, verr)
		}
		hybrid := hybridSearchResults(lexical, vector, maxDocResults)
		vecTop := vector
		if len(vecTop) > maxDocResults {
			vecTop = vecTop[:maxDocResults]
		}
		files := func(n int, f func(i int) string) []string {
			out := make([]string, 0, n)
			for i := 0; i < n; i++ {
				out = append(out, f(i))
			}
			return out
		}
		lexFiles := files(len(lexical), func(i int) string { return lexical[i].File })
		vecFiles := files(len(vecTop), func(i int) string { return vecTop[i].File })
		hybFiles := files(len(hybrid), func(i int) string { return hybrid[i].File })
		r := row{c: c, class: class}
		r.lex.rank, r.vec.rank, r.hyb.rank = firstRank(lexFiles, want), firstRank(vecFiles, want), firstRank(hybFiles, want)
		if len(lexFiles) > 0 {
			r.lex.top1 = normalizedKnowledgePath(lexFiles[0])
		}
		if len(vecFiles) > 0 {
			r.vec.top1 = normalizedKnowledgePath(vecFiles[0])
			r.vecTopScore = vecTop[0].VectorScore
		}
		strength, _ := lexicalEvidence(query, lexical)
		r.weak = strength == "weak"
		r.agree = r.lex.top1 != "" && r.lex.top1 == r.vec.top1
		rows = append(rows, r)
	}

	type agg struct {
		n, hits int
		rr      float64
	}
	score := func(pick func(r row) modeRank) agg {
		var a agg
		for _, r := range rows {
			if r.class != retrievalClassScored {
				continue
			}
			a.n++
			if k := pick(r).rank; k > 0 {
				a.hits++
				a.rr += 1 / float64(k)
			}
		}
		return a
	}
	cell := func(a agg) string {
		if a.n == 0 {
			return "-"
		}
		return fmt.Sprintf("%d/%d (%.1f%%) | %.3f", a.hits, a.n, 100*float64(a.hits)/float64(a.n), a.rr/float64(a.n))
	}
	var b strings.Builder
	fmt.Fprintf(&b, "# Retrieval modes on the final r5 build (real model %s)\n\n", idx.Model)
	fmt.Fprintf(&b, "Corpus: %d files in knowledge/manifest.txt; index: %d chunks. Cases: %d total.\n\n", len(entries), len(idx.Chunks), len(rows))
	counts := map[string]int{}
	for _, r := range rows {
		counts[r.class]++
	}
	fmt.Fprintf(&b, "Scored (answer is in the shipped documents): %d. Out of corpus: %d. Negative: %d.\n\n", counts[retrievalClassScored], counts[retrievalClassOutOfCorpus], counts[retrievalClassNegative])
	b.WriteString("| Mode | Found in top 5 | MRR |\n|---|---|---|\n")
	fmt.Fprintf(&b, "| keyword | %s |\n", cell(score(func(r row) modeRank { return r.lex })))
	fmt.Fprintf(&b, "| vector | %s |\n", cell(score(func(r row) modeRank { return r.vec })))
	fmt.Fprintf(&b, "| hybrid | %s |\n\n", cell(score(func(r row) modeRank { return r.hyb })))

	// Cases where the modes differ.
	b.WriteString("## Cases where a mode misses or the modes differ (scored cases)\n\n")
	diff := 0
	for _, r := range rows {
		if r.class != retrievalClassScored {
			continue
		}
		if r.lex.rank != r.vec.rank || r.lex.rank != r.hyb.rank || r.hyb.rank == 0 {
			diff++
			fmt.Fprintf(&b, "- %s: keyword rank %d, vector rank %d, hybrid rank %d (0 = not found)\n", r.c.ID, r.lex.rank, r.vec.rank, r.hyb.rank)
		}
	}
	if diff == 0 {
		b.WriteString("- none\n")
	}

	// Agreement of keyword and vector, split by the weak-evidence flag (phase 6 rule).
	b.WriteString("\n## Does keyword search agree with vector search? (same top document)\n\n")
	b.WriteString("| Group | Cases | Same top document |\n|---|---|---|\n")
	groups := []struct {
		name string
		pick func(r row) bool
	}{
		{"answerable, not flagged weak", func(r row) bool { return r.class == retrievalClassScored && !r.weak }},
		{"answerable, flagged weak", func(r row) bool { return r.class == retrievalClassScored && r.weak }},
		{"not in the documents, flagged weak", func(r row) bool { return r.class != retrievalClassScored && r.weak }},
		{"not in the documents, not flagged", func(r row) bool { return r.class != retrievalClassScored && !r.weak }},
	}
	for _, g := range groups {
		n, same := 0, 0
		for _, r := range rows {
			if g.pick(r) {
				n++
				if r.agree {
					same++
				}
			}
		}
		if n == 0 {
			fmt.Fprintf(&b, "| %s | 0 | - |\n", g.name)
		} else {
			fmt.Fprintf(&b, "| %s | %d | %d (%.0f%%) |\n", g.name, n, same, 100*float64(same)/float64(n))
		}
	}

	// Can the vector score alone tell answerable from not answerable?
	var ans, non []float64
	for _, r := range rows {
		if r.class == retrievalClassScored {
			ans = append(ans, r.vecTopScore)
		} else {
			non = append(non, r.vecTopScore)
		}
	}
	sort.Float64s(ans)
	sort.Float64s(non)
	if len(ans) > 0 && len(non) > 0 {
		fmt.Fprintf(&b, "\n## Top vector score\n\nAnswerable: lowest %.3f, highest %.3f. Not in the documents: lowest %.3f, highest %.3f. ", ans[0], ans[len(ans)-1], non[0], non[len(non)-1])
		if non[len(non)-1] >= ans[0] {
			b.WriteString("The ranges overlap, so a vector-score threshold alone cannot decide whether the documents cover a question.\n")
		} else {
			b.WriteString("The ranges do not overlap on this sample.\n")
		}
	}
	b.WriteString("\nCaveat: small sample written by the project; keyword terms were not tuned to these questions, but the weak-evidence rule was chosen on them.\n")

	report := b.String()
	t.Log("\n" + report)
	if path := strings.TrimSpace(os.Getenv("RAG_EVAL_MODES_REPORT")); path != "" {
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			t.Fatalf("create report folder: %v", err)
		}
		if err := os.WriteFile(path, []byte(report), 0o644); err != nil {
			t.Fatalf("write report: %v", err)
		}
	}
	if counts[retrievalClassScored] == 0 {
		t.Fatal("no scored cases: the corpus and the cases do not match")
	}
}
