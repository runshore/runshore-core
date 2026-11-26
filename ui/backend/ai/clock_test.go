package ai

import (
	"strings"
	"testing"
	"time"
)

func TestCurrentTimeLineShowsLocalAndUTC(t *testing.T) {
	loc := time.FixedZone("BST", 3600)
	got := currentTimeLine(time.Date(2026, 10, 7, 20, 41, 0, 0, loc))
	for _, want := range []string{"Wednesday 7 October 2026, 20:41 BST (UTC+01:00)", "2026-10-07 19:41 UTC", "observed_at"} {
		if !strings.Contains(got, want) {
			t.Errorf("missing %q in %q", want, got)
		}
	}
}

func TestSystemPromptContainsCurrentTime(t *testing.T) {
	for _, scope := range []string{"", "aws"} {
		p := systemPrompt(scope)
		if !strings.Contains(p, "CURRENT TIME (platform server clock") {
			t.Errorf("scope %q: system prompt has no current time", scope)
		}
		if strings.Contains(p, "%!") {
			t.Errorf("scope %q: formatting error in prompt", scope)
		}
	}
}
