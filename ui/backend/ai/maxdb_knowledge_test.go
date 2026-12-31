package ai

import (
	"path/filepath"
	"strings"
	"testing"
)

func TestQuestionNamingMaxDBSearchesMaxDBDocuments(t *testing.T) {
	for query, want := range map[string]string{
		"How do I back up MaxDB?":            maxDBKnowledge,
		"what is SAP MAXDB log full":         maxDBKnowledge,
		"How do I back up MySQL?":            "mysql",
		"max db_block_size for this cluster": "mysql",
	} {
		if got := knowledgeDatabaseForQuery(query, "mysql"); got != want {
			t.Errorf("knowledgeDatabaseForQuery(%q) = %q, want %q", query, got, want)
		}
	}
}

func TestMaxDBPagesStayOutOfOtherEnginesAnswers(t *testing.T) {
	page := "MaxDB to PostgreSQL migration"
	if !knowledgeMatchesDatabase(maxDBKnowledge, "docs/reference/maxdb-to-postgresql-migration.md", page, "FIXED becomes numeric") {
		t.Error("the migration page must answer a MaxDB question")
	}
	for _, selected := range []string{"mysql", "postgres", "mongodb"} {
		if knowledgeMatchesDatabase(selected, "docs/reference/maxdb-dba-guide.md", "Back up", "backup_start") {
			t.Errorf("a MaxDB page leaked into a %s search", selected)
		}
	}
	if knowledgeMatchesDatabase(maxDBKnowledge, "docs/deployment-guides/mysql-deployment.md", "Validate", "PXC") {
		t.Error("a MySQL page must not answer a MaxDB question")
	}
}

// The questions a learner asks, with another engine selected in the UI, must
// reach the MaxDB documents in the repository.
func TestMaxDBQuestionsFindMaxDBDocuments(t *testing.T) {
	root := filepath.Clean(filepath.Join("..", "..", "..", "docs"))
	for _, query := range []string{
		"How do I deploy MaxDB?",
		"How do I back up a MaxDB database with dbmcli?",
		"What is a savepoint in MaxDB?",
		"MaxDB log full, what do I do?",
		"How do I migrate MaxDB to PostgreSQL?",
		"Which PostgreSQL type replaces MaxDB FIXED?",
	} {
		results, _, _ := searchKnowledge(root, query, knowledgeDatabaseForQuery(query, "mysql"))
		if len(results) == 0 {
			t.Errorf("%q found nothing", query)
			continue
		}
		if !strings.Contains(strings.ToLower(results[0].File), "maxdb") {
			t.Errorf("%q: top result is %s, want a MaxDB document", query, results[0].File)
		}
	}
}
