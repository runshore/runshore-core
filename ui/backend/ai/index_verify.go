package ai

import (
	"fmt"
	"sort"
)

// verifyRAGIndex checks that an index describes exactly the corpus that ships:
// the right model and chunker, one entry for every current chunk with the same
// hash and text, and no entry for a chunk (or a whole file) that is not in the
// corpus. It returns one line per problem; an empty result means the index is
// current. It reads nothing from disk, so the release build and the product
// can use the same check.
func verifyRAGIndex(idx *ragIndex, chunks []knowledgeChunk, wantModel string, wantDims int) []string {
	var problems []string
	if idx == nil {
		return []string{"no index"}
	}
	if err := idx.validate(); err != nil {
		problems = append(problems, "invalid index: "+err.Error())
	}
	if idx.Model != wantModel {
		problems = append(problems, fmt.Sprintf("model is %q, release requires %q", idx.Model, wantModel))
	}
	if idx.Dims != wantDims {
		problems = append(problems, fmt.Sprintf("dimensions are %d, release requires %d", idx.Dims, wantDims))
	}
	if idx.ChunkMin != chunkMinChars || idx.ChunkMax != chunkMaxChars {
		problems = append(problems, fmt.Sprintf("built with chunk size %d..%d, current chunker uses %d..%d", idx.ChunkMin, idx.ChunkMax, chunkMinChars, chunkMaxChars))
	}

	current := make(map[string]knowledgeChunk, len(chunks))
	sources := map[string]bool{}
	for _, c := range chunks {
		current[c.ID] = c
		sources[c.Source] = true
	}
	inIndex := make(map[string]bool, len(idx.Chunks))
	for _, e := range idx.Chunks {
		inIndex[e.ID] = true
		c, ok := current[e.ID]
		switch {
		case !sources[e.Source]:
			problems = append(problems, fmt.Sprintf("chunk %s comes from %s, which is not in the shipped corpus", e.ID, e.Source))
		case !ok:
			problems = append(problems, fmt.Sprintf("chunk %s no longer exists in %s", e.ID, e.Source))
		case e.Hash != c.Hash || e.Text != c.Text:
			problems = append(problems, fmt.Sprintf("chunk %s was built from older text of %s", e.ID, e.Source))
		}
	}
	for _, c := range chunks {
		if !inIndex[c.ID] {
			problems = append(problems, fmt.Sprintf("chunk %s of %s is not in the index", c.ID, c.Source))
		}
	}
	sort.Strings(problems)
	return problems
}
