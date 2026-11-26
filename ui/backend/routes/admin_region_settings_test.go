package routes

import "testing"

// One region setting per cloud, in setup and ADMIN (both read
// credentialRegistry), each scoped to its own cloud and never secret.
func TestRegionSettingsForEveryCloud(t *testing.T) {
	want := map[string]string{"AWS_REGION": "aws", "AZURE_LOCATION": "azure", "GCP_REGION": "gcp"}
	for key, cloud := range want {
		var def *credentialDef
		for i := range credentialRegistry {
			if credentialRegistry[i].Key == key {
				def = &credentialRegistry[i]
			}
		}
		if def == nil {
			t.Errorf("%s missing from the settings registry (setup + ADMIN)", key)
			continue
		}
		if len(def.Scopes) != 1 || def.Scopes[0] != cloud {
			t.Errorf("%s should be scoped to %s, got %v", key, cloud, def.Scopes)
		}
		if def.Secret {
			t.Errorf("%s is not a secret", key)
		}
		if credentialHelp[key] == "" {
			t.Errorf("%s has no help text", key)
		}
	}
}

func TestRegionFormats(t *testing.T) {
	cases := []struct {
		key, value string
		ok         bool
	}{
		{"AZURE_LOCATION", "uksouth", true},
		{"AZURE_LOCATION", "westeurope", true},
		{"AZURE_LOCATION", "UK South", false},
		{"AZURE_LOCATION", "uk-south", false},
		{"GCP_REGION", "europe-west1", true},
		{"GCP_REGION", "us-central1", true},
		{"GCP_REGION", "europe-west1-b", false},
		{"GCP_REGION", "europe west1", false},
		{"AWS_REGION", "eu-west-1", true},
	}
	for _, c := range cases {
		ok, _, checked := checkValueFormat(c.key, c.value)
		if !checked || ok != c.ok {
			t.Errorf("%s=%q: got ok=%v checked=%v, want ok=%v", c.key, c.value, ok, checked, c.ok)
		}
	}
}
