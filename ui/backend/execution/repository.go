package execution

import (
	"fmt"
	"os"
	"path/filepath"
)

// RepositoryRoot discovers the repository root by walking upward from the
// backend process working directory.
//
// The repository root is identified by directories that belong to the
// platform-orchestration repository rather than by assuming the backend was
// launched from one particular directory.
//
// This allows the backend to be started from:
//
//	<repo>
//	<repo>/ui/backend
//	<repo>/ui
//
// without changing repository-relative script resolution.
func RepositoryRoot() (string, error) {
	wd, err := os.Getwd()
	if err != nil {
		return "", fmt.Errorf("get working directory: %w", err)
	}

	current := filepath.Clean(wd)

	for {
		dbPlatform := filepath.Join(current, "db-platform")
		uiBackend := filepath.Join(current, "ui", "backend")

		dbInfo, dbErr := os.Stat(dbPlatform)
		uiInfo, uiErr := os.Stat(uiBackend)

		if dbErr == nil &&
			dbInfo.IsDir() &&
			uiErr == nil &&
			uiInfo.IsDir() {
			return current, nil
		}

		parent := filepath.Dir(current)

		if parent == current {
			break
		}

		current = parent
	}

	return "", fmt.Errorf(
		"repository root not found from working directory %s",
		wd,
	)
}
