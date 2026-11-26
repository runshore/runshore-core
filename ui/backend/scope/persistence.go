package scope

import (
	"encoding/json"
	"os"
	"path/filepath"
	"time"

	"database-assessment-platform/model"
)

const (
	defaultProvider = "kubernetes"
	stateDirectory  = "runtime/state"
	stateFile       = "runtime/state/scope.json"
)

func load(repoRoot string) (model.Scope, error) {

	path := filepath.Join(repoRoot, stateFile)

	data, err := os.ReadFile(path)
	if err != nil {
		if os.IsNotExist(err) {
			scope := model.Scope{
				Provider: defaultProvider,
				Updated:  time.Now().UTC().Format(time.RFC3339),
			}

			if err := save(repoRoot, scope); err != nil {
				return model.Scope{}, err
			}

			return scope, nil
		}

		return model.Scope{}, err
	}

	var scope model.Scope

	if err := json.Unmarshal(data, &scope); err != nil {
		return model.Scope{}, err
	}

	if scope.Provider == "" {
		scope.Provider = defaultProvider
	}

	if scope.Updated == "" {
		scope.Updated = time.Now().UTC().Format(time.RFC3339)
	}

	return scope, nil
}

func save(repoRoot string, scope model.Scope) error {

	dir := filepath.Join(repoRoot, stateDirectory)

	if err := os.MkdirAll(dir, 0755); err != nil {
		return err
	}

	scope.Updated = time.Now().UTC().Format(time.RFC3339)

	data, err := json.MarshalIndent(scope, "", "  ")
	if err != nil {
		return err
	}

	// dbplat-scope-timeout: write a temp file, then rename it (atomic), so
	// readers never need the lock.
	target := filepath.Join(repoRoot, stateFile)
	tmp := target + ".tmp"
	if err := os.WriteFile(tmp, data, 0644); err != nil {
		return err
	}
	return os.Rename(tmp, target)
}
