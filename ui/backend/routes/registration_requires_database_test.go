package routes

import (
	"os/exec"
	"strings"
	"testing"
)

func TestGuardedRegisterCommand(t *testing.T) {
	cmd := "bash observability/splunk/registration/kubernetes/mongodb/register.sh"
	deployed := func(string) (bool, string) { return false, "" }
	if got := guardedRegisterCommand("mongodb", "splunk", cmd, deployed); got != cmd {
		t.Fatalf("deployed database must run the script, got %q", got)
	}
	gone := func(string) (bool, string) {
		return true, "Database is not deployed (namespace mongodb absent) -- nothing can be registered"
	}
	got := guardedRegisterCommand("mongodb", "splunk", cmd, gone)
	if strings.Contains(got, "register.sh") {
		t.Fatalf("absent database must not run the script: %q", got)
	}
	out, err := exec.Command("bash", "-c", got).CombinedOutput()
	if err == nil {
		t.Fatal("blocked REGISTER must fail")
	}
	for _, want := range []string{"[BLOCKED] SPLUNK REGISTER (MongoDB)", "namespace mongodb absent", "Nothing was changed", "DEPLOY MongoDB"} {
		if !strings.Contains(string(out), want) {
			t.Errorf("message lacks %q:\n%s", want, out)
		}
	}
}

func TestDockerDatabaseAbsent(t *testing.T) {
	old := dockerContainerExists
	defer func() { dockerContainerExists = old }()
	for _, c := range []struct{ exists, known, want bool }{
		{false, true, true},   // container really absent -> blocked
		{true, true, false},   // deployed -> register
		{false, false, false}, // Docker not answering -> not judged here
	} {
		dockerContainerExists = func(string) (bool, bool) { return c.exists, c.known }
		if got, _ := dockerDatabaseAbsent("mysql"); got != c.want {
			t.Fatalf("exists=%v known=%v: got %v want %v", c.exists, c.known, got, c.want)
		}
	}
	dockerContainerExists = func(string) (bool, bool) { return false, true }
	if got, _ := dockerDatabaseAbsent("oracle"); got {
		t.Fatal("unknown database must not be judged")
	}
}
