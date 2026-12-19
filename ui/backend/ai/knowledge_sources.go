package ai

// knowledge_sources.go - RunShore 2 r5 phase 5. Structured citations for the
// local knowledge base. The server records exactly which passages search_runbooks
// returned to the model during a turn, checks which of them the answer names, and
// flags file paths in the answer that were never retrieved. The UI shows this next
// to the answer, so a reader can trace a statement to a file and line range.

import (
	"encoding/json"
	"regexp"
	"sort"
	"strconv"
	"strings"
)

const maxKnowledgePassagesPerFile = 3

// KnowledgeSource is one retrieved passage of the shipped knowledge base.
type KnowledgeSource struct {
	File      string `json:"file"`
	Heading   string `json:"heading,omitempty"`
	LineStart int    `json:"line_start"`
	LineEnd   int    `json:"line_end"`
	Cited     bool   `json:"cited"` // the answer names this file
}

// knowledgeCollector gathers what search_runbooks showed the model.
type knowledgeCollector struct {
	passages []KnowledgeSource
	seen     map[string]bool
	weak     int // searches whose evidence was weak
	adequate int
	text     strings.Builder // retrieved text, lower-case, for the unverified-path check
}

var knowledgePathPattern = regexp.MustCompile(`\b(?:docs|support|scripts|knowledge|learning|platform)/[A-Za-z0-9_./-]+\.(?:md|sh|yaml|yml|txt)\b`)

// add records the passages in one search_runbooks tool result (the JSON the model received).
func (k *knowledgeCollector) add(content string) {
	var res struct {
		Data struct {
			EvidenceStrength string `json:"evidence_strength"`
			Results          []struct {
				File      string `json:"file"`
				Heading   string `json:"heading"`
				LineStart int    `json:"line_start"`
				LineEnd   int    `json:"line_end"`
				Text      string `json:"text"`
			} `json:"results"`
		} `json:"data"`
	}
	if json.Unmarshal([]byte(content), &res) != nil {
		return
	}
	switch res.Data.EvidenceStrength {
	case "weak":
		k.weak++
	case "adequate":
		k.adequate++
	}
	if k.seen == nil {
		k.seen = map[string]bool{}
	}
	for _, r := range res.Data.Results {
		file := normalizedKnowledgePath(r.File)
		if file == "" || file == "." {
			continue
		}
		key := file + "|" + r.Heading + "|" + strconv.Itoa(r.LineStart) + "|" + strconv.Itoa(r.LineEnd)
		if k.seen[key] {
			continue
		}
		k.seen[key] = true
		k.passages = append(k.passages, KnowledgeSource{File: file, Heading: r.Heading, LineStart: r.LineStart, LineEnd: r.LineEnd})
		k.text.WriteString(strings.ToLower(r.Text))
		k.text.WriteByte('\n')
	}
}

// finish marks which retrieved files the answer names and lists file paths the
// answer mentions that were neither retrieved nor present in retrieved text.
// Cited files come first; at most maxKnowledgePassagesPerFile passages per file.
func (k *knowledgeCollector) finish(answer string) ([]KnowledgeSource, []string) {
	if len(k.passages) == 0 && answer == "" {
		return nil, nil
	}
	lower := strings.ToLower(answer)
	retrievedFiles := map[string]bool{}
	for _, p := range k.passages {
		retrievedFiles[strings.ToLower(p.File)] = true
	}
	perFile := map[string]int{}
	var out []KnowledgeSource
	for _, p := range k.passages {
		p.Cited = strings.Contains(lower, strings.ToLower(p.File)) || strings.Contains(lower, strings.ToLower(baseName(p.File)))
		if perFile[p.File] >= maxKnowledgePassagesPerFile {
			continue
		}
		perFile[p.File]++
		out = append(out, p)
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].Cited && !out[j].Cited })

	var unverified []string
	seenPath := map[string]bool{}
	retrievedText := k.text.String()
	for _, m := range knowledgePathPattern.FindAllString(answer, -1) {
		lm := strings.ToLower(m)
		if seenPath[lm] || retrievedFiles[lm] || strings.Contains(retrievedText, lm) {
			continue
		}
		seenPath[lm] = true
		unverified = append(unverified, m)
	}
	return out, unverified
}

// evidenceStrength is "weak" when every search this turn found only a poor match.
func (k *knowledgeCollector) evidenceStrength() string {
	if k.weak > 0 && k.adequate == 0 {
		return "weak"
	}
	return ""
}

func baseName(p string) string {
	if i := strings.LastIndex(p, "/"); i >= 0 {
		return p[i+1:]
	}
	return p
}
