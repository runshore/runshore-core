package routes

import (
	"strings"
	"testing"
)

func TestEveryCredentialHasHelp(t *testing.T) {
	for _, def := range credentialRegistry {
		if credentialHelp[def.Key] == "" {
			t.Errorf("%s has no 'where to find it' help", def.Key)
		}
	}
	for k := range credentialHelp {
		found := false
		for _, def := range credentialRegistry {
			found = found || def.Key == k
		}
		if !found {
			t.Errorf("help for unknown key %s", k)
		}
	}
}

func TestToolFilterEverySpelling(t *testing.T) {
	byKey := map[string]credentialDef{}
	for _, d := range credentialRegistry {
		byKey[d.Key] = d
	}
	cases := []struct {
		key, tool string
		want      bool
	}{
		{"NEW_RELIC_LICENSE_KEY", "New Relic", true},
		{"NEW_RELIC_LICENSE_KEY", "new-relic", true},
		{"NEW_RELIC_LICENSE_KEY", "pmm", false},
		{"PMM_SERVER_TOKEN", "PMM", true},
		{"PMM_SERVER_TOKEN", "splunk", false},
		{"SPLUNK_ADMIN_PASSWORD", "Splunk", true},
		{"AWS_ACCESS_KEY_ID", "splunk", true}, // infrastructure: every tool
		{"NEW_RELIC_LICENSE_KEY", "", true},   // no tool: everything (panel today)
	}
	for _, c := range cases {
		if got := credentialVisibleFull(byKey[c.key], "", "", c.tool); got != c.want {
			t.Errorf("%s with tool %q = %v, want %v", c.key, c.tool, got, c.want)
		}
	}
}

func TestPostgresBackupFieldsOnlyForPostgres(t *testing.T) {
	for _, def := range credentialRegistry {
		if !strings.HasPrefix(def.Key, "POSTGRES_") {
			continue
		}
		if credentialVisibleFull(def, "", "mysql", "") || !credentialVisibleFull(def, "", "postgresql", "") {
			t.Errorf("%s must show for PostgreSQL only", def.Key)
		}
	}
}
