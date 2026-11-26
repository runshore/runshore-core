package routes

import "testing"

// dbplat-workload-timer: one setting for every scope and database, not secret,
// with help text and a 0..1440 minute check.
func TestWorkloadTimeLimitSetting(t *testing.T) {
	var def *credentialDef
	for i := range credentialRegistry {
		if credentialRegistry[i].Key == "WORKLOAD_MAX_MINUTES" {
			def = &credentialRegistry[i]
		}
	}
	if def == nil {
		t.Fatal("WORKLOAD_MAX_MINUTES missing from the settings registry (setup + ADMIN)")
	}
	if def.Secret || len(def.Scopes) != 0 || len(def.Databases) != 0 {
		t.Errorf("should be a plain setting for every scope and database: %+v", *def)
	}
	if credentialHelp["WORKLOAD_MAX_MINUTES"] == "" {
		t.Error("no help text")
	}
	for v, want := range map[string]bool{"60": true, "0": true, "1440": true, "5": true, "1441": false, "-5": false, "1h": false, "": false, "99999": false} {
		if ok, _ := validateSingle("WORKLOAD_MAX_MINUTES", v); ok != want {
			t.Errorf("validateSingle(%q) = %v, want %v", v, ok, want)
		}
	}
}
