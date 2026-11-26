package routes

// dbplat-nr-dashboards: the New Relic User API key shows for every database
// and scope (New Relic only), and only a NRAK- key is accepted.

import (
	"strings"
	"testing"
)

func TestNewRelicUserAPIKeyEveryDatabaseAndScope(t *testing.T) {
	for _, scope := range []string{"docker", "kubernetes", "aws", "azure", "gcp"} {
		for db := range databaseSpellings {
			if !strings.Contains(","+visibleKeys(scope, db)+",", ",NEW_RELIC_USER_API_KEY,") {
				t.Errorf("NEW_RELIC_USER_API_KEY hidden for %s on %s", db, scope)
			}
		}
	}
	var def credentialDef
	for _, d := range credentialRegistry {
		if d.Key == "NEW_RELIC_USER_API_KEY" {
			def = d
		}
	}
	if !def.Secret {
		t.Fatal("NEW_RELIC_USER_API_KEY must be secret")
	}
	if credentialVisibleFull(def, "", "", "pmm") || !credentialVisibleFull(def, "", "", "New Relic") {
		t.Error("NEW_RELIC_USER_API_KEY must belong to New Relic only")
	}
	if ok, _ := validateSingle("NEW_RELIC_USER_API_KEY", "abc123"); ok {
		t.Error("a non-NRAK value was accepted")
	}
	if ok, _ := validateSingle("NEW_RELIC_USER_API_KEY", "NRAK-"+strings.Repeat("A", 27)); !ok {
		t.Error("a NRAK- key was refused")
	}
}
