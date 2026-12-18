package ai

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestDatabaseContextMatchesKnowledge(t *testing.T) {
	tests := []struct {
		name, database, source, heading, content string
		want                                     bool
	}{
		{"mysql path", "mysql", "docs/mysql/backup.md", "Backup", "Create a physical backup", true},
		{"postgres path excluded", "mysql", "docs/postgres/backup.md", "Backup", "Create a base backup", false},
		{"postgres content excluded", "mysql", "docs/shared/recovery.md", "Recovery", "Restore the PostgreSQL WAL archive", false},
		{"neutral reference retained", "mysql", "docs/shared/recovery.md", "Recovery", "Validate the backup chain before restore", true},
		{"multi-engine section excluded", "mysql", "docs/shared/compare.md", "Comparison", "MySQL and PostgreSQL have different backup models", false},
		{"mongodb path excluded", "mysql", "docs/mongodb/backup.md", "Backup", "Use PBM", false},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := knowledgeMatchesDatabase(tt.database, tt.source, tt.heading, tt.content); got != tt.want {
				t.Fatalf("knowledgeMatchesDatabase() = %v, want %v", got, tt.want)
			}
		})
	}
}

func TestNearestFilteredExcludesOtherDatabaseChunks(t *testing.T) {
	idx := &ragIndex{
		Dims: 2,
		Chunks: []ragIndexEntry{
			{ID: "pg", Source: "docs/postgres/backup.md", Heading: "PostgreSQL backup", Text: "WAL backup", Vector: []float32{1, 0}},
			{ID: "my", Source: "docs/mysql/backup.md", Heading: "MySQL backup", Text: "PITR backup", Vector: []float32{1, 0}},
		},
	}
	hits, err := idx.nearestFiltered([]float32{1, 0}, 10, func(chunk ragIndexEntry) bool {
		return ragChunkMatchesDatabase("mysql", chunk)
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(hits) != 1 || idx.Chunks[hits[0].Index].ID != "my" {
		t.Fatalf("filtered hits = %+v, want only MySQL chunk", hits)
	}
}

func TestEvidenceFileDatabaseIsolation(t *testing.T) {
	tests := []struct {
		name, source, path, database string
		want                         bool
	}{
		{"mysql workload", "runtime/evidence", "workload/kubernetes/mysql/run/run.json", "mysql", true},
		{"postgres workload hidden", "runtime/evidence", "workload/kubernetes/postgres/run/run.json", "mysql", false},
		{"mysql dedicated source", "runtime/replication/mysql", "kubernetes/replica/result.txt", "mysql", true},
		{"neutral shared event", "runtime/evidence", "shared/cluster-event.log", "mysql", true},
		{"mixed results ledger hidden", "runtime/results", "results.jsonl", "mysql", false},
		{"untagged service log hidden", "logs", "go-core.log", "mysql", false},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := evidencePathMatchesDatabase(tt.source, tt.path, tt.database); got != tt.want {
				t.Fatalf("evidencePathMatchesDatabase() = %v, want %v", got, tt.want)
			}
		})
	}
}

func TestBindSessionDatabase(t *testing.T) {
	bound, err := bindSessionDatabase("search_runbooks", json.RawMessage(`{"query":"latest backup"}`), "MYSQL")
	if err != nil {
		t.Fatal(err)
	}
	args, err := decodeToolArgs("search_runbooks", toolSpecs["search_runbooks"], bound)
	if err != nil {
		t.Fatal(err)
	}
	if args.Database != "mysql" {
		t.Fatalf("bound database = %q, want mysql", args.Database)
	}
	if _, err := bindSessionDatabase("get_workload_state", json.RawMessage(`{}`), "mysql"); err != nil {
		t.Fatal(err)
	}
	if _, err := bindSessionDatabase("search_runbooks", json.RawMessage(`{"query":"x","database":"postgres"}`), "mysql"); err == nil || !strings.Contains(err.Error(), "cross-engine") {
		t.Fatalf("cross-engine request error = %v, want cross-engine rejection", err)
	}
}

func TestSystemPromptCarriesSelectedDatabaseEvidenceRules(t *testing.T) {
	prompt := systemPrompt("kubernetes", "mysql")
	for _, expected := range []string{
		`selected database platform "mysql"`,
		"never omit the database filter",
		"use list_evidence first",
		"search_runbooks only for reviewed technical guidance",
	} {
		if !strings.Contains(prompt, expected) {
			t.Errorf("database-scoped prompt missing %q", expected)
		}
	}
}

func TestChatRejectsUnsupportedSelectedDatabase(t *testing.T) {
	a := newTestAgent(&Client{}, &fakeProvider{}, 1)
	rec := postChat(t, a, `{"message":"x","database":"oracle"}`)
	if rec.Code != 400 {
		t.Fatalf("status = %d, want 400; body=%s", rec.Code, rec.Body.String())
	}
}
