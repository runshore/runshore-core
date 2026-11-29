package routes

import "testing"

// runshore-connection-result: a Monitor / Discover / Activity / Assess / Unregister outcome must not
// overwrite the connection result (a failed Monitor check on an unregistered database blocked Register).
func TestActionSetsConnectionResult(t *testing.T) {
	for action, want := range map[string]bool{
		"test": true, "register": true,
		"monitor": false, "discover": false, "activity": false, "assess": false, "unregister": false,
	} {
		if got := actionSetsConnectionResult(action); got != want {
			t.Errorf("actionSetsConnectionResult(%q) = %v, want %v", action, got, want)
		}
	}
}
