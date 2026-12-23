package routes

// scoreboard_timings_test.go (dbplat-scoreboard-timings, dbplat-timings-v2)

import (
	"os"
	"path/filepath"
	"strconv"
	"testing"
	"time"
)

func writeTimingFiles(t *testing.T, ledger, underLoad, insights string) string {
	t.Helper()
	root := t.TempDir()
	dir := filepath.Join(root, "runtime", "results")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "results.jsonl"), []byte(ledger), 0o644); err != nil {
		t.Fatal(err)
	}
	if underLoad != "" {
		_ = os.WriteFile(filepath.Join(dir, "under_load.jsonl"), []byte(underLoad), 0o644)
	}
	if insights != "" {
		ev := filepath.Join(root, "runtime", "evidence", "insights", "kubernetes")
		_ = os.MkdirAll(ev, 0o755)
		_ = os.WriteFile(filepath.Join(ev, "workload-insights-postgres-20261102_104909.json"), []byte(insights), 0o644)
	}
	return root
}

func TestTimingsCountsEveryRunHonestly(t *testing.T) {
	root := writeTimingFiles(t, `
{"database":"mysql","scope":"kubernetes","test":"FAILOVER","check":"OVERALL","outcome":"PASS","end":100,"duration_s":30}
{"database":"mysql","scope":"kubernetes","test":"FAILOVER","check":"STEP-1","outcome":"PASS","end":100,"duration_s":999}
{"database":"mysql","scope":"kubernetes","test":"FAILOVER","check":"OVERALL","outcome":"PASS","end":300,"duration_s":20}
{"database":"mysql","scope":"kubernetes","test":"FAILOVER","check":"OVERALL","outcome":"FAIL","end":350,"duration_s":3}
{"database":"mysql","scope":"kubernetes","test":"FAILOVER","check":"OVERALL","outcome":"FAIL","end":380,"duration_s":null}
{"database":"mysql","scope":"kubernetes","test":"FAILOVER","check":"OVERALL","outcome":"PASS","end":200,"duration_s":40}
{"database":"mysql","scope":"kubernetes","test":"FAILOVER","check":"OVERALL","outcome":"FAIL","end":400,"duration_s":90}
not json
`, "", "")
	got := loadAssessmentTimings(root)["mysql"]["kubernetes"]["FAILOVER"]
	if got.Runs != 6 || got.Passed != 3 || got.Failed != 2 || got.NotStarted != 1 || got.Untimed != 1 {
		t.Fatalf("counts: %+v", got)
	}
	if got.Passed+got.Failed+got.NotStarted != got.Runs {
		t.Fatalf("passed + failed + not started must equal runs: %+v", got)
	}
	if got.LatestSeconds != 90 || got.LatestOutcome != "FAIL" || got.TypicalSeconds != 30 || got.BestSeconds != 20 {
		t.Fatalf("times: %+v", got)
	}
}

func TestTimingsUntimedRunsStillCount(t *testing.T) {
	root := writeTimingFiles(t, `
{"database":"mongodb","scope":"kubernetes","test":"PITR","check":"OVERALL","outcome":"PASS","end":10,"duration_s":30}
{"database":"mongodb","scope":"kubernetes","test":"PITR","check":"OVERALL","outcome":"FAIL","end":20}
{"database":"mongodb","scope":"kubernetes","test":"PITR","check":"OVERALL","outcome":"PASS","end":30,"duration_s":null}
`, "", "")
	got := loadAssessmentTimings(root)["mongodb"]["kubernetes"]["PITR"]
	if got.Runs != 3 || got.Passed != 2 || got.Failed != 1 || got.Untimed != 2 || !got.LatestUntimed || got.TypicalSeconds != 30 {
		t.Fatalf("untimed runs: %+v", got)
	}
}

func TestTimingsUnderLoadFromInsightsAndMarkers(t *testing.T) {
	root := writeTimingFiles(t, `
{"database":"postgres","scope":"kubernetes","test":"FAILOVER","check":"OVERALL","outcome":"PASS","run_id":"failover_a","start":1000,"end":1040,"duration_s":40}
{"database":"postgres","scope":"kubernetes","test":"FAILOVER","check":"OVERALL","outcome":"PASS","run_id":"failover_b","start":2000,"end":2042,"duration_s":42}
{"database":"postgres","scope":"kubernetes","test":"FAILOVER","check":"OVERALL","outcome":"PASS","run_id":"failover_c","start":3000,"end":3078,"duration_s":78}
{"database":"postgres","scope":"kubernetes","test":"REPLICATION","check":"OVERALL","outcome":"PASS","run_id":"replication_d","start":4000,"end":4013,"duration_s":13}
`, `{"database":"postgres","scope":"kubernetes","time":3995,"caller":"1"}
{"database":"mysql","scope":"kubernetes","time":3000}
`, `{"database":"postgres","tests":[{"test":"FAILOVER","run_id":"failover_c"}]}`)
	all := loadAssessmentTimings(root)["postgres"]["kubernetes"]
	f := all["FAILOVER"]
	if !f.LatestUnderLoad || f.UnderLoad != 1 || f.TypicalSeconds != 41 || f.TypicalUnderLoadSecond != 78 || f.BestSeconds != 40 {
		t.Fatalf("failover: %+v", f)
	}
	if r := all["REPLICATION"]; !r.LatestUnderLoad || r.TypicalUnderLoadSecond != 13 || r.TypicalSeconds != 0 {
		t.Fatalf("replication: %+v", r)
	}
}

func TestTimingsWindowLeavesOutOldRuns(t *testing.T) {
	now := float64(time.Now().Unix())
	old := now - 40*24*3600
	root := writeTimingFiles(t, `
{"database":"mongodb","scope":"kubernetes","test":"FAILOVER","check":"OVERALL","outcome":"FAIL","end":`+ftoa(old)+`,"duration_s":3603}
{"database":"mongodb","scope":"kubernetes","test":"FAILOVER","check":"OVERALL","outcome":"PASS","end":`+ftoa(now-3600)+`,"duration_s":52}
`, "", "")
	if all := loadAssessmentTimings(root)["mongodb"]["kubernetes"]["FAILOVER"]; all.Runs != 2 || all.Failed != 1 {
		t.Fatalf("all time: %+v", all)
	}
	if rec := loadAssessmentTimingsRecent(root)["mongodb"]["kubernetes"]["FAILOVER"]; rec.Runs != 1 || rec.Passed != 1 || rec.Failed != 0 {
		t.Fatalf("last 30 days: %+v", rec)
	}
}

func TestTimingsScopesNeverMixedAndMissingLedgerEmpty(t *testing.T) {
	root := writeTimingFiles(t, `
{"database":"postgres","scope":"kubernetes","test":"PITR","check":"OVERALL","outcome":"PASS","end":1,"duration_s":100}
{"database":"postgres","scope":"kubernetes","test":"PITR","check":"OVERALL","outcome":"PASS","end":2,"duration_s":121}
{"database":"postgres","scope":"aws","test":"PITR","check":"OVERALL","outcome":"PASS","end":3,"duration_s":500}
`, "", "")
	all := loadAssessmentTimings(root)
	if k := all["postgres"]["kubernetes"]["PITR"]; k.Runs != 2 || k.TypicalSeconds != 111 || k.BestSeconds != 100 {
		t.Fatalf("kubernetes: %+v", k)
	}
	if a := all["postgres"]["aws"]["PITR"]; a.Runs != 1 || a.BestSeconds != 500 {
		t.Fatalf("aws: %+v", a)
	}
	if got := loadAssessmentTimings(t.TempDir()); len(got) != 0 {
		t.Fatalf("want empty, got %v", got)
	}
}

func ftoa(f float64) string { return strconv.FormatInt(int64(f), 10) }

func TestTimingsRecentPointsForTheTrend(t *testing.T) {
	lines := ""
	for i := 1; i <= 45; i++ {
		lines += `{"database":"mysql","scope":"kubernetes","test":"FAILOVER","check":"OVERALL","outcome":"PASS","end":` + strconv.Itoa(i*100) + `,"duration_s":` + strconv.Itoa(i) + "}\n"
	}
	lines += `{"database":"mysql","scope":"kubernetes","test":"FAILOVER","check":"OVERALL","outcome":"FAIL","end":9999}` + "\n"
	got := loadAssessmentTimings(writeTimingFiles(t, lines, "", ""))["mysql"]["kubernetes"]["FAILOVER"]
	if len(got.Recent) != 40 || got.Recent[0].Seconds != 6 || got.Recent[39].Seconds != 45 || got.Runs != 46 {
		t.Fatalf("recent: %d points, first %+v, last %+v, runs %d", len(got.Recent), got.Recent[0], got.Recent[len(got.Recent)-1], got.Runs)
	}
}
