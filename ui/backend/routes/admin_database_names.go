package routes

// admin_database_names.go -- one canonical name per database (V1 fix,
// 2026-10-07). The ADMIN panel sends the UI's database label lowercased
// (e.g. "postgresql"), but the credential registry uses "postgres", so
// PMM was hidden for PostgreSQL. Every spelling of EVERY database is
// mapped here, so all four databases behave the same way.

import "strings"

// canonicalDatabases are the names used in credentialRegistry.Databases.
var canonicalDatabases = []string{"mysql", "postgres", "mongodb", "sybase"}

// databaseAliases: key = lowercase name with spaces, '-' and '_' removed.
var databaseAliases = map[string]string{
	"mysql": "mysql", "pxc": "mysql", "perconaxtradb": "mysql", "perconaxtradbcluster": "mysql",
	"postgres": "postgres", "postgresql": "postgres", "pg": "postgres", "cnpg": "postgres", "cloudnativepg": "postgres",
	"mongodb": "mongodb", "mongo": "mongodb", "psmdb": "mongodb", "perconaservermongodb": "mongodb",
	"sybase": "sybase", "ase": "sybase", "sapase": "sybase", "sybasease": "sybase",
}

// canonicalDatabase maps any spelling to the registry name. Unknown names
// pass through lowercased (only all-database credentials then match, as before).
func canonicalDatabase(name string) string {
	n := strings.ToLower(strings.TrimSpace(name))
	key := strings.NewReplacer(" ", "", "-", "", "_", "").Replace(n)
	if c, ok := databaseAliases[key]; ok {
		return c
	}
	return n
}

// credentialVisible is the single filter used by GET /api/v1/admin/credentials.
func credentialVisible(def credentialDef, scope, database string) bool {
	if scope != "" && !scopeApplies(def.Scopes, scope) {
		return false
	}
	if database != "" && !scopeApplies(def.Databases, canonicalDatabase(database)) {
		return false
	}
	return true
}
