package execution

import "testing"

func TestScriptRunningCountsOnlyRunningMatchingScripts(t *testing.T) {
	const p = "bash scripts/maintenance/tei_control.sh "
	set := func(id string, e *ExecutionStatus) {
		executionsMu.Lock()
		defer executionsMu.Unlock()
		if e == nil {
			delete(executions, id)
			return
		}
		executions[id] = e
	}
	for _, id := range []string{"t-a", "t-b", "t-c"} {
		id := id
		t.Cleanup(func() { set(id, nil) })
	}

	if ScriptRunning(p) {
		t.Fatal("nothing is running yet")
	}
	set("t-a", &ExecutionStatus{Status: "success", Script: p + "on"})
	set("t-b", &ExecutionStatus{Status: "running", Script: "bash other.sh"})
	if ScriptRunning(p) {
		t.Fatal("a finished run or an unrelated script must not count")
	}
	set("t-c", &ExecutionStatus{Status: "running", Script: p + "off"})
	if !ScriptRunning(p) {
		t.Fatal("a running TEI action must count")
	}
}
