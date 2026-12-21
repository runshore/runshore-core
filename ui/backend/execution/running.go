package execution

import "strings"

// ScriptRunning reports whether an asynchronous execution whose script starts with
// prefix is still running. RunShore 2 r5 phase 10: the TEI on/off button uses it to
// refuse a second action while one is in progress.
func ScriptRunning(prefix string) bool {
	executionsMu.RLock()
	defer executionsMu.RUnlock()
	for _, e := range executions {
		if e != nil && e.Status == "running" && strings.HasPrefix(e.Script, prefix) {
			return true
		}
	}
	return false
}
