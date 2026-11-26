package routes

import (
	"sort"
	"strings"
	"testing"
)

var databaseSpellings = map[string][]string{
	"mysql":    {"mysql", "MySQL", "PXC", "Percona XtraDB Cluster"},
	"postgres": {"postgres", "PostgreSQL", "postgresql", "pg", "CNPG", "CloudNativePG"},
	"mongodb":  {"mongodb", "MongoDB", "mongo", "PSMDB", "Percona Server MongoDB"},
	"sybase":   {"sybase", "Sybase", "ASE", "SAP ASE", "sap-ase", "Sybase ASE"},
}

func visibleKeys(scope, db string) string {
	var ks []string
	for _, d := range credentialRegistry {
		if credentialVisible(d, scope, db) {
			ks = append(ks, d.Key)
		}
	}
	sort.Strings(ks)
	return strings.Join(ks, ",")
}

func TestEveryDatabaseSpellingIsCanonical(t *testing.T) {
	if len(databaseSpellings) != len(canonicalDatabases) {
		t.Fatalf("spelling table covers %d databases, registry has %d", len(databaseSpellings), len(canonicalDatabases))
	}
	for canon, spellings := range databaseSpellings {
		for _, s := range spellings {
			if got := canonicalDatabase(s); got != canon {
				t.Errorf("canonicalDatabase(%q) = %q, want %q", s, got, canon)
			}
		}
	}
}

func TestRegistryUsesOnlyCanonicalDatabaseNames(t *testing.T) {
	ok := map[string]bool{}
	for _, c := range canonicalDatabases {
		ok[c] = true
	}
	for _, d := range credentialRegistry {
		for _, db := range d.Databases {
			if !ok[db] {
				t.Errorf("%s lists database %q, not one of %v", d.Key, db, canonicalDatabases)
			}
		}
	}
}

// Consistency rule: for every database and every scope, all spellings of
// that database must show exactly the same credentials.
func TestSameCredentialsForEverySpellingInEveryScope(t *testing.T) {
	for _, scope := range []string{"", "docker", "kubernetes", "aws", "azure", "gcp"} {
		for canon, spellings := range databaseSpellings {
			want := visibleKeys(scope, canon)
			for _, s := range spellings {
				if got := visibleKeys(scope, s); got != want {
					t.Errorf("scope %q db %q: %s, want %s (as %q)", scope, s, got, want, canon)
				}
			}
		}
	}
}

func TestDatabaseSpecificCredentials(t *testing.T) {
	has := func(db, key string) bool { return strings.Contains(","+visibleKeys("kubernetes", db)+",", ","+key+",") }
	for _, db := range []string{"MySQL", "PostgreSQL", "MongoDB"} {
		if !has(db, "PMM_SERVER_TOKEN") {
			t.Errorf("PMM_SERVER_TOKEN hidden for %s", db)
		}
		if has(db, "NEW_RELIC_INSERT_KEY") {
			t.Errorf("Sybase-only key shown for %s", db)
		}
	}
	if has("SAP ASE", "PMM_SERVER_TOKEN") {
		t.Error("PMM shown for Sybase (not supported)")
	}
	if !has("SAP ASE", "NEW_RELIC_INSERT_KEY") || !has("Sybase", "NEW_RELIC_ACCOUNT_ID") {
		t.Error("Sybase New Relic keys hidden")
	}
	for db := range databaseSpellings {
		if !has(db, "NEW_RELIC_LICENSE_KEY") {
			t.Errorf("NEW_RELIC_LICENSE_KEY hidden for %s", db)
		}
	}
}

func TestUnknownDatabasePassesThrough(t *testing.T) {
	if canonicalDatabase(" Oracle ") != "oracle" {
		t.Fatal("unknown database not passed through lowercased")
	}
}
