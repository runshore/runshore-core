package ai

import (
	"strings"
	"testing"
)

// dbplat-interpret: the interpretation rules reach the prompt on every scope,
// and the grounding rules they depend on are still there.
func TestInterpretationRulesInPrompt(t *testing.T) {
	for _, scope := range []string{"", "kubernetes", "aws", "azure", "gcp"} {
		p := systemPrompt(scope)
		for _, want := range []string{"INTERPRETING FINDINGS", "**Findings**", "**Interpretation**", "**Impact**", "**Next step**",
			"Confirmed", "Likely", "Possible", "known-harmless-messages.md", "runtime/executions",
			"GROUNDING RULES", "Never present an inference as an observed fact", "Distinguish correlation from causation"} {
			if !strings.Contains(p, want) {
				t.Errorf("scope %q: system prompt missing %q", scope, want)
			}
		}
		if strings.Contains(p, "%!") {
			t.Errorf("scope %q: formatting error in prompt", scope)
		}
	}
}
