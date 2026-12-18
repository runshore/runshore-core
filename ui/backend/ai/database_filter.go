package ai

import (
	"path/filepath"
	"strings"
)

// databaseMarkers extracts explicit database-engine identifiers from source
// paths, headings and content. Multi-engine sections are considered ambiguous.
func databaseMarkers(values ...string) map[string]bool {
	found := make(map[string]bool)
	for _, value := range values {
		tokens := strings.FieldsFunc(strings.ToLower(value), func(r rune) bool {
			return !((r >= 'a' && r <= 'z') || (r >= '0' && r <= '9'))
		})
		for _, token := range tokens {
			switch token {
			case "postgres", "postgresql", "pg", "cnpg":
				found["postgres"] = true
			case "mysql", "percona", "pxc", "mariadb":
				found["mysql"] = true
			case "mongo", "mongodb", "psmdb":
				found["mongodb"] = true
			case "sybase", "ase", "sapase":
				found["sybase"] = true
			}
		}
	}
	return found
}

func databaseContextMatches(database, source, heading, content string) bool {
	database = normalizeDatabase(strings.ToLower(strings.TrimSpace(database)))
	if database == "" {
		return true
	}
	markers := databaseMarkers(source, heading, content)
	if len(markers) == 0 {
		return true // engine-neutral reference material
	}
	return len(markers) == 1 && markers[database]
}

func knowledgeMatchesDatabase(database, source, heading, content string) bool {
	return databaseContextMatches(database, source, heading, content)
}

func ragChunkMatchesDatabase(database string, chunk ragIndexEntry) bool {
	return databaseContextMatches(database, chunk.Source, chunk.Heading, chunk.Text)
}

func evidencePathMatchesDatabase(sourcePath, relativePath, database string) bool {
	database = normalizeDatabase(strings.ToLower(strings.TrimSpace(database)))
	if database == "" {
		return true
	}
	fullPath := filepath.ToSlash(filepath.Join(sourcePath, relativePath))
	markers := databaseMarkers(fullPath)
	if len(markers) > 0 {
		return len(markers) == 1 && markers[database]
	}
	clean := strings.Trim(filepath.Clean(filepath.FromSlash(fullPath)), string(filepath.Separator))
	clean = filepath.ToSlash(clean)
	// These are aggregate logs/ledgers. If a filename has no engine marker,
	// it may contain records for multiple database engines and is not returned.
	for _, aggregate := range []string{
		"runtime/results", "runtime/executions", "logs",
		"runtime/logs/platform", "shared/logs/platform",
	} {
		if clean == aggregate || strings.HasPrefix(clean, aggregate+"/") {
			return false
		}
	}
	return true // untagged shared event files are engine-neutral.
}
