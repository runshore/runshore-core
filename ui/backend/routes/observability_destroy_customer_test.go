package routes

import (
	"errors"
	"os"
	"strings"
	"testing"
)

var guardCustomerDBUsersReal = guardCustomerDBUsers

// TestMain: no customer database uses any tool unless a test says so, so no test reads the real
// repository's customer list.
func TestMain(m *testing.M) {
	guardCustomerDBUsers = func(string) ([]string, error) { return nil, nil }
	os.Exit(m.Run())
}

func TestDestroyRefusedWhileCustomerDBRegistered(t *testing.T) {
	old, oldD, oldK := guardCustomerDBUsers, guardDiscoverDocker, guardDiscoverKubernetes
	defer func() { guardCustomerDBUsers, guardDiscoverDocker, guardDiscoverKubernetes = old, oldD, oldK }()
	guardDiscoverDocker = fakeDiscover(nil)
	guardDiscoverKubernetes = fakeDiscover(nil)
	guardCustomerDBUsers = func(tool string) ([]string, error) {
		if tool == "splunk" {
			return []string{"orders-postgres", "wordpress-mysql"}, nil
		}
		return nil, nil
	}
	for _, scope := range []string{"docker", "kubernetes", "aws"} {
		msg := observabilityDestroyBlocked("splunk", scope)
		if !strings.Contains(msg, "[BLOCKED]") || !strings.Contains(msg, "orders-postgres, wordpress-mysql") {
			t.Errorf("%s: %q", scope, msg)
		}
		if cmd, blocked := observabilityDestroyCommand("splunk", scope, "destroy"); cmd != "" || blocked == "" {
			t.Errorf("%s command: %q %q", scope, cmd, blocked)
		}
	}
	if msg := observabilityDestroyBlocked("pmm", "docker"); msg != "" {
		t.Errorf("pmm has no customer users: %q", msg)
	}
	guardCustomerDBUsers = func(string) ([]string, error) { return nil, errors.New("unreadable") }
	if msg := observabilityDestroyBlocked("pmm", "docker"); !strings.Contains(msg, "Could not read") {
		t.Errorf("unreadable list must refuse: %q", msg)
	}
}

func TestGuardCustomerDBUsersReadsTheStore(t *testing.T) {
	r, _ := cdbServer(t)
	cdbDo(r, "POST", "/api/v1/observe/customer-databases", cdbGood)
	users, err := guardCustomerDBUsersReal("pmm")
	if err != nil || len(users) != 0 {
		t.Errorf("an unregistered database is not a user: %v %v", users, err)
	}
}

func TestInsertKeyRefusesUserAPIKey(t *testing.T) {
	if ok, reason := validateSingle("NEW_RELIC_INSERT_KEY", "NRAK-"+strings.Repeat("A", 27)); ok || !strings.Contains(reason, "NRII-") {
		t.Errorf("NRAK- accepted: %v %q", ok, reason)
	}
}
