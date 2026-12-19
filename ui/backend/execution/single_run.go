package execution

// runningExecutionLocked returns the execution of this exact command that is
// still running, or nil. The caller must hold executionsMu.
func runningExecutionLocked(script string) *ExecutionStatus {
	for _, e := range executions {
		if e.Status == "running" && e.Script == script {
			return e
		}
	}
	return nil
}
