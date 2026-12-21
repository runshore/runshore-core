package ai

import (
	"fmt"
	"strings"
	"testing"
)

func searchResultJSON(passages ...[4]any) string {
	var items []string
	for _, p := range passages {
		items = append(items, fmt.Sprintf(`{"file":%q,"heading":%q,"line_start":%d,"line_end":%d,"text":"body"}`, p[0], p[1], p[2], p[3]))
	}
	return `{"tool":"search_runbooks","available":true,"data":{"results":[` + strings.Join(items, ",") + `]}}`
}

func TestKnowledgeCollectorMarksCitedFilesAndFlagsUnretrievedPaths(t *testing.T) {
	var k knowledgeCollector
	k.add(searchResultJSON(
		[4]any{"docs/troubleshooting/disk-space.md", "Check node disk space", 5, 14},
		[4]any{"support/free_docker_space.sh", "", 1, 20},
		[4]any{"docs/CLIENT_SETUP.md", "Before you start", 3, 9},
	))
	sources, unverified := k.finish("Run the report from docs/troubleshooting/disk-space.md, then see free_docker_space.sh. Also docs/made-up-guide.md says so.")
	if len(sources) != 3 {
		t.Fatalf("got %d sources, want 3: %+v", len(sources), sources)
	}
	if !sources[0].Cited || !sources[1].Cited || sources[2].Cited {
		t.Fatalf("cited flags wrong (cited files must come first): %+v", sources)
	}
	if sources[0].File != "docs/troubleshooting/disk-space.md" || sources[0].LineStart != 5 || sources[0].LineEnd != 14 || sources[0].Heading != "Check node disk space" {
		t.Fatalf("file, heading or lines lost: %+v", sources[0])
	}
	if len(unverified) != 1 || unverified[0] != "docs/made-up-guide.md" {
		t.Fatalf("unverified = %v, want only docs/made-up-guide.md", unverified)
	}
}

func TestKnowledgeCollectorDoesNotFlagPathsThatAppearInRetrievedText(t *testing.T) {
	var k knowledgeCollector
	k.add(`{"data":{"results":[{"file":"docs/ask-ai-search.md","heading":"Turn TEI on or off","line_start":1,"line_end":9,"text":"Run bash scripts/maintenance/tei_control.sh on"}]}}`)
	_, unverified := k.finish("Use scripts/maintenance/tei_control.sh as described in docs/ask-ai-search.md.")
	if len(unverified) != 0 {
		t.Fatalf("a path quoted by a retrieved passage must not be flagged: %v", unverified)
	}
}

func TestKnowledgeCollectorDedupesAndCapsPassagesPerFile(t *testing.T) {
	var k knowledgeCollector
	for i := 0; i < 2; i++ {
		k.add(searchResultJSON(
			[4]any{"docs/a.md", "h1", 1, 5}, [4]any{"docs/a.md", "h2", 6, 9},
			[4]any{"docs/a.md", "h3", 10, 12}, [4]any{"docs/a.md", "h4", 13, 20},
		))
	}
	sources, _ := k.finish("nothing named")
	if len(sources) != maxKnowledgePassagesPerFile {
		t.Fatalf("got %d passages for one file, want the cap of %d", len(sources), maxKnowledgePassagesPerFile)
	}
	for _, s := range sources {
		if s.Cited {
			t.Fatalf("an answer that names no file must cite nothing: %+v", s)
		}
	}
}

func TestKnowledgeCollectorIgnoresUnusableToolResults(t *testing.T) {
	var k knowledgeCollector
	k.add("not json")
	k.add(`{"available":false,"error":"x"}`)
	sources, unverified := k.finish("A plain answer with no file names.")
	if len(sources) != 0 || len(unverified) != 0 {
		t.Fatalf("expected nothing, got %+v %v", sources, unverified)
	}
}

func TestKnowledgeCollectorReportsWeakOnlyWhenEverySearchWasWeak(t *testing.T) {
	var k knowledgeCollector
	k.add(`{"data":{"evidence_strength":"weak","results":[]}}`)
	if k.evidenceStrength() != "weak" {
		t.Fatal("one weak search and nothing else must be weak")
	}
	k.add(`{"data":{"evidence_strength":"adequate","results":[]}}`)
	if k.evidenceStrength() != "" {
		t.Fatal("an adequate search in the same turn must clear the flag")
	}
	var none knowledgeCollector
	if none.evidenceStrength() != "" {
		t.Fatal("no search means no flag")
	}
}
