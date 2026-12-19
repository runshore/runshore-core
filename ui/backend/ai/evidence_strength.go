package ai

// evidence_strength.go - RunShore 2 r5 phase 6. A soft "found nothing" signal.
// Keyword retrieval always returns the closest passages, even for a question
// the documents do not cover. This rule tells the model, and the reader, when
// the best passage shares too few of the question's terms to be trusted. It
// removes nothing and refuses nothing: the passages are still returned.
//
// Measured on 38 answerable and 26 out-of-corpus questions (ADR-003 review,
// phase 6): flagging "fewer than 3 question terms in the best passage"
// flags 1 of 38 answerable questions and 19 of 26 out-of-corpus questions.
// Vector similarity could not separate them (earlier measurement), so the rule
// uses keyword evidence only.

import (
	"fmt"
	"strings"
)

const evidenceMinTerms = 3

// lexicalEvidence describes how well the best keyword passage covers the question.
// strength is "adequate" or "weak"; note is empty when adequate.
func lexicalEvidence(query string, lexical []knowledgeResult) (strength, note string) {
	terms := queryTerms(query)
	if len(terms) == 0 || len(lexical) == 0 {
		return "weak", "No passage of the shipped RunShore documents matched this question. State that the documents do not cover it; do not answer as if they did."
	}
	best := strings.ToLower(lexical[0].Heading + " " + lexical[0].Text)
	matched := 0
	for _, t := range terms {
		if countTerm(best, t) > 0 {
			matched++
		}
	}
	if matched >= min(evidenceMinTerms, len(terms)) {
		return "adequate", ""
	}
	return "weak", fmt.Sprintf("Weak match: the best passage contains only %d of the question's %d key terms, so the shipped RunShore documents may not cover this. Say what the documents do and do not cover; do not present general knowledge as RunShore guidance.", matched, len(terms))
}
