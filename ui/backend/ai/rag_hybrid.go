package ai

import (
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

const ragRRFConstant = 60

type ragSearchResult struct {
	SourceType   string  `json:"source_type"`
	File         string  `json:"file"`
	Heading      string  `json:"heading,omitempty"`
	LineStart    int     `json:"line_start"`
	LineEnd      int     `json:"line_end"`
	Text         string  `json:"text"`
	LexicalScore int     `json:"lexical_score,omitempty"`
	LexicalRank  int     `json:"lexical_rank,omitempty"`
	VectorRank   int     `json:"vector_rank,omitempty"`
	VectorScore  float64 `json:"vector_score,omitempty"`
	FusionScore  float64 `json:"fusion_score,omitempty"`
	IndexChunkID string  `json:"index_chunk_id,omitempty"`
}

func normalizedKnowledgePath(path string) string {
	return strings.TrimPrefix(filepath.ToSlash(filepath.Clean(strings.TrimSpace(path))), "./")
}

func lineOverlap(aStart, aEnd, bStart, bEnd int) int {
	start := aStart
	if bStart > start {
		start = bStart
	}
	end := aEnd
	if bEnd < end {
		end = bEnd
	}
	if start <= 0 || end < start {
		return 0
	}
	return end - start + 1
}

// hybridSearchResults fuses the existing lexical section results with vector
// chunk results. A lexical section is aligned to a vector chunk only when the
// source path matches and their line ranges overlap. Filename-only matching is
// deliberately avoided because a document can contain many unrelated sections.
func configuredRAGRetrievalMode() (string, error) {
	mode := strings.ToLower(strings.TrimSpace(os.Getenv("RAG_RETRIEVAL_MODE")))
	if mode == "" {
		return "hybrid", nil
	}
	switch mode {
	case "lexical", "vector", "hybrid":
		return mode, nil
	default:
		return "lexical", fmt.Errorf("unsupported RAG_RETRIEVAL_MODE %q; using lexical retrieval", mode)
	}
}

func hybridSearchResults(lexical []knowledgeResult, vector []ragSearchResult, limit int) []ragSearchResult {
	out := make([]ragSearchResult, 0, len(vector)+len(lexical))
	for _, result := range vector {
		out = append(out, result)
	}

	for lexicalRank, lex := range lexical {
		best := -1
		bestOverlap := 0
		for i := range out {
			if out[i].VectorRank == 0 || normalizedKnowledgePath(out[i].File) != normalizedKnowledgePath(lex.File) {
				continue
			}
			overlap := lineOverlap(out[i].LineStart, out[i].LineEnd, lex.LineStart, lex.LineEnd)
			if overlap > bestOverlap {
				best, bestOverlap = i, overlap
			}
		}
		if best >= 0 {
			if out[best].LexicalRank == 0 || lexicalRank+1 < out[best].LexicalRank {
				out[best].LexicalRank = lexicalRank + 1
				out[best].LexicalScore = lex.Score
			}
			continue
		}
		out = append(out, ragSearchResult{
			SourceType:   lex.SourceType,
			File:         lex.File,
			Heading:      lex.Heading,
			LineStart:    lex.LineStart,
			LineEnd:      lex.LineEnd,
			Text:         lex.Text,
			LexicalScore: lex.Score,
			LexicalRank:  lexicalRank + 1,
		})
	}

	for i := range out {
		if out[i].LexicalRank > 0 {
			out[i].FusionScore += 1.0 / float64(ragRRFConstant+out[i].LexicalRank)
		}
		if out[i].VectorRank > 0 {
			out[i].FusionScore += 1.0 / float64(ragRRFConstant+out[i].VectorRank)
		}
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].FusionScore == out[j].FusionScore {
			if out[i].VectorRank == out[j].VectorRank {
				return out[i].LexicalRank < out[j].LexicalRank
			}
			if out[i].VectorRank == 0 {
				return false
			}
			if out[j].VectorRank == 0 {
				return true
			}
			return out[i].VectorRank < out[j].VectorRank
		}
		return out[i].FusionScore > out[j].FusionScore
	})
	if limit > 0 && len(out) > limit {
		out = out[:limit]
	}
	return out
}
