package routes

import "testing"

func TestDatabaseAbsent(t *testing.T) {
	old := namespaceExists
	defer func() { namespaceExists = old }()
	cases := []struct {
		exists, known, want bool
	}{
		{false, true, true},   // namespace really absent -> not registered
		{true, true, false},   // deployed -> normal check decides
		{false, false, false}, // cluster unreachable -> normal check decides
	}
	for _, c := range cases {
		namespaceExists = func(string) (bool, bool) { return c.exists, c.known }
		if got, _ := databaseAbsent("postgres"); got != c.want {
			t.Fatalf("exists=%v known=%v: got %v want %v", c.exists, c.known, got, c.want)
		}
	}
	namespaceExists = func(string) (bool, bool) { return false, true }
	if got, _ := databaseAbsent("oracle"); got {
		t.Fatal("unknown database must not be judged")
	}
}
