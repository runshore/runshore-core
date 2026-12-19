package routes

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// TestRecoverScriptsExistForAllDatabases keeps RECOVER consistent: every
// database has an executable recover script, and the route knows about it.
func TestRecoverScriptsExistForAllDatabases(t *testing.T) {
	root := filepath.Join("..", "..", "..")
	src, err := os.ReadFile("platform_kubernetes.go")
	if err != nil {
		t.Fatal(err)
	}
	for _, db := range []string{"mysql", "postgres", "mongodb", "sybase"} {
		rel := "db-platform/" + db + "/deploy/kubernetes/recover_cluster.sh"
		st, err := os.Stat(filepath.Join(root, filepath.FromSlash(rel)))
		if err != nil {
			t.Errorf("%s: no recover script (%s)", db, rel)
			continue
		}
		if st.Mode()&0o111 == 0 {
			t.Errorf("%s: recover script is not executable", db)
		}
		if !strings.Contains(string(src), `"`+rel+`"`) {
			t.Errorf("%s: recover route does not point at %s", db, rel)
		}
	}
}
