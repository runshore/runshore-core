package routes

import "testing"

// The Anthropic key is a normal ADMIN setting: listed, secret, explained.
func TestAnthropicKeyInAdmin(t *testing.T) {
	found := false
	for _, d := range credentialRegistry {
		if d.Key == "ANTHROPIC_API_KEY" {
			found = true
			if !d.Secret {
				t.Fatal("ANTHROPIC_API_KEY must be secret")
			}
		}
	}
	if !found {
		t.Fatal("ANTHROPIC_API_KEY is not an ADMIN setting")
	}
	if credentialHelp["ANTHROPIC_API_KEY"] == "" {
		t.Fatal("ANTHROPIC_API_KEY has no help text")
	}
	if ok, msg := validateSingle("ANTHROPIC_API_KEY", "sk-ant-api03-test"); !ok {
		t.Fatalf("ADMIN rejects a well-formed key: %s", msg)
	}
}
