package routes

// runshore-cdb-password-v1: Change password refuses an empty or multi-line password.

import (
	"strings"
	"testing"
)

func TestCustomerDBNewPasswordValidation(t *testing.T) {
	for _, ok := range []string{"x", strings.Repeat("a", 48), "p@ss w0rd!'\"$"} {
		if p := validateCustomerDBNewPassword(ok); p != "" {
			t.Errorf("%q refused: %s", ok, p)
		}
	}
	for _, bad := range []string{"", "two\nlines", "cr\r", strings.Repeat("a", 201)} {
		if validateCustomerDBNewPassword(bad) == "" {
			t.Errorf("%q accepted", bad)
		}
	}
}
