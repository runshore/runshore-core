package routes

// scoreboard_timings.go (dbplat-scoreboard-timings, dbplat-timings-v2) -- how long each test
// took, under the assessment scoreboard. The same rules for every database and every scope.
//
// Source: the results ledger, runtime/results/results.jsonl (platform/lib/results_ledger.py),
// one "OVERALL" record per test run, built from the test's own evidence files.
//
// Per database, scope and test (PITR, FAILOVER, REPLICATION), counted honestly:
//
//	runs         every run, timed or not
//	passed       runs that passed
//	failed       runs that ran and failed
//	not_started  runs refused within 5 seconds (nothing was failed over / restored) --
//	             shown apart from failures; passed + failed + not_started = runs
//	untimed      runs whose start time was not recorded (counted, but not timed)
//	latest       the newest run: seconds (0 when untimed), outcome, when it ended, under load?
//	typical      median of the passed, timed runs WITHOUT a workload
//	typical_under_load  the same for runs WITH a workload running (resilience under load)
//	best         the fastest passed, timed run without a workload
//
// "Under load" = a workload was running during the test, from two sources:
//   - Insights reports (runtime/evidence/insights/<scope>/*.json): the tests they found
//     overlapping a workload, by run_id
//   - runtime/results/under_load.jsonl: written by the clean start (stop_inflight.sh
//     --keep-workload) when a test starts while a workload runs
//
// Two windows: all time, and the last 30 days (the scoreboard's default view).
// Scopes are never mixed: a minikube time is only compared with minikube times.

import (
	"bufio"
	"encoding/json"
	"math"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

const (
	timingNotStartedSeconds = 5   // a failure this quick means the test refused to start
	timingWindowDays        = 30  // the default view
	timingUnderLoadMatch    = 180 // seconds between a clean-start marker and a test's start
)

// AssessmentTiming is one database + scope + test in one window.
type AssessmentTiming struct {
	LatestSeconds          int    `json:"latest_s"`
	LatestOutcome          string `json:"latest_outcome"`
	LatestEnded            string `json:"latest_ended,omitempty"`
	LatestUntimed          bool   `json:"latest_untimed,omitempty"`
	LatestUnderLoad        bool   `json:"latest_under_load,omitempty"`
	LatestNotStarted       bool   `json:"latest_not_started,omitempty"`
	TypicalSeconds         int    `json:"typical_s,omitempty"`
	TypicalUnderLoadSecond int    `json:"typical_under_load_s,omitempty"`
	BestSeconds            int    `json:"best_s,omitempty"`
	Runs                   int    `json:"runs"`
	Passed                 int    `json:"passed"`
	Failed                 int    `json:"failed"`
	NotStarted             int    `json:"not_started"`
	Untimed                int    `json:"untimed"`
	UnderLoad              int    `json:"under_load"`
	FirstRun               string `json:"first_run,omitempty"`
	// Recent: the last 40 timed runs, oldest first, for the trend chart (dbplat-timings-charts).
	Recent []TimingPoint `json:"recent,omitempty"`
}

// TimingPoint is one timed run: when it ended, how long it took, and how it went.
type TimingPoint struct {
	End        int64  `json:"t"`
	Seconds    int    `json:"s"`
	Outcome    string `json:"o"`
	UnderLoad  bool   `json:"l,omitempty"`
	NotStarted bool   `json:"n,omitempty"`
}

const timingRecentPoints = 40

type ledgerTimingRecord struct {
	Database string   `json:"database"`
	Scope    string   `json:"scope"`
	Test     string   `json:"test"`
	Check    string   `json:"check"`
	Outcome  string   `json:"outcome"`
	RunID    string   `json:"run_id"`
	Start    *float64 `json:"start"`
	End      float64  `json:"end"`
	Duration *float64 `json:"duration_s"`
}

type timingRun struct {
	start, end float64
	seconds    int
	timed      bool
	outcome    string
	underLoad  bool
}

func readJSONLines(path string, each func([]byte)) {
	f, err := os.Open(path)
	if err != nil {
		return
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 0, 64*1024), 8*1024*1024)
	for sc.Scan() {
		if line := strings.TrimSpace(sc.Text()); line != "" {
			each([]byte(line))
		}
	}
}

// underLoadSources returns run_ids found under load by Insights, and clean-start markers
// (database|scope -> start times) for tests started while a workload ran.
func underLoadSources(repoRoot string) (map[string]bool, map[string][]float64) {
	ids := map[string]bool{}
	marks := map[string][]float64{}
	files, _ := filepath.Glob(filepath.Join(repoRoot, "runtime", "evidence", "insights", "*", "workload-insights-*.json"))
	for _, f := range files {
		b, err := os.ReadFile(f)
		if err != nil {
			continue
		}
		var rep struct {
			Tests []struct {
				RunID string `json:"run_id"`
			} `json:"tests"`
		}
		if json.Unmarshal(b, &rep) != nil {
			continue
		}
		for _, t := range rep.Tests {
			if t.RunID != "" {
				ids[t.RunID] = true
			}
		}
	}
	readJSONLines(filepath.Join(repoRoot, "runtime", "results", "under_load.jsonl"), func(line []byte) {
		var m struct {
			Database string  `json:"database"`
			Scope    string  `json:"scope"`
			Time     float64 `json:"time"`
		}
		if json.Unmarshal(line, &m) == nil && m.Database != "" && m.Time > 0 {
			k := strings.ToLower(m.Database) + "|" + strings.ToLower(m.Scope)
			marks[k] = append(marks[k], m.Time)
		}
	})
	return ids, marks
}

func median(v []int) int {
	if len(v) == 0 {
		return 0
	}
	sort.Ints(v)
	if len(v)%2 == 1 {
		return v[len(v)/2]
	}
	return (v[len(v)/2-1] + v[len(v)/2] + 1) / 2
}

func summariseTimings(list []timingRun) AssessmentTiming {
	sort.SliceStable(list, func(i, j int) bool { return list[i].end < list[j].end })
	last := list[len(list)-1]
	t := AssessmentTiming{
		LatestSeconds: last.seconds, LatestOutcome: last.outcome, LatestUntimed: !last.timed,
		LatestUnderLoad: last.underLoad, Runs: len(list),
	}
	if last.outcome != scoreboardStatusPass && last.timed && last.seconds <= timingNotStartedSeconds {
		t.LatestNotStarted = true
	}
	if last.end > 0 {
		t.LatestEnded = time.Unix(int64(last.end), 0).UTC().Format(time.RFC3339)
	}
	if list[0].end > 0 {
		t.FirstRun = time.Unix(int64(list[0].end), 0).UTC().Format(time.RFC3339)
	}
	normal, loaded := []int{}, []int{}
	for _, r := range list {
		if !r.timed {
			t.Untimed++
		}
		if r.underLoad {
			t.UnderLoad++
		}
		switch {
		case r.outcome == scoreboardStatusPass:
			t.Passed++
			if r.timed && r.underLoad {
				loaded = append(loaded, r.seconds)
			} else if r.timed {
				normal = append(normal, r.seconds)
			}
		case r.timed && r.seconds <= timingNotStartedSeconds:
			t.NotStarted++
		default:
			t.Failed++
		}
	}
	for _, r := range list {
		if r.timed {
			t.Recent = append(t.Recent, TimingPoint{End: int64(r.end), Seconds: r.seconds, Outcome: r.outcome, UnderLoad: r.underLoad,
				NotStarted: r.outcome != scoreboardStatusPass && r.seconds <= timingNotStartedSeconds})
		}
	}
	if len(t.Recent) > timingRecentPoints {
		t.Recent = t.Recent[len(t.Recent)-timingRecentPoints:]
	}
	t.TypicalSeconds = median(normal)
	t.TypicalUnderLoadSecond = median(loaded)
	if len(normal) > 0 {
		t.BestSeconds = normal[0] // sorted by median()
	}
	return t
}

// loadAssessmentTimingsWindow returns platform -> scope -> test -> timing for runs that ended
// at or after `since` (0 = all time). A missing ledger simply means no timings yet.
func loadAssessmentTimingsWindow(repoRoot string, since float64) map[string]map[string]map[string]AssessmentTiming {
	out := map[string]map[string]map[string]AssessmentTiming{}
	ids, marks := underLoadSources(repoRoot)
	runs := map[[3]string][]timingRun{}
	readJSONLines(filepath.Join(repoRoot, "runtime", "results", "results.jsonl"), func(line []byte) {
		var r ledgerTimingRecord
		if json.Unmarshal(line, &r) != nil || r.Check != "OVERALL" || r.End < since {
			return
		}
		key := [3]string{strings.ToLower(r.Database), strings.ToLower(r.Scope), strings.ToUpper(r.Test)}
		if key[0] == "" || key[1] == "" || key[2] == "" {
			return
		}
		run := timingRun{end: r.End, outcome: strings.ToUpper(r.Outcome)}
		if r.Duration != nil && *r.Duration >= 0 {
			run.timed, run.seconds = true, int(math.Round(*r.Duration))
		}
		run.start = r.End - float64(run.seconds)
		if r.Start != nil && *r.Start > 0 {
			run.start = *r.Start
		}
		run.underLoad = r.RunID != "" && ids[r.RunID]
		for _, m := range marks[key[0]+"|"+key[1]] {
			if math.Abs(m-run.start) <= timingUnderLoadMatch {
				run.underLoad = true
			}
		}
		runs[key] = append(runs[key], run)
	})
	for key, list := range runs {
		db, scope, test := key[0], key[1], key[2]
		if out[db] == nil {
			out[db] = map[string]map[string]AssessmentTiming{}
		}
		if out[db][scope] == nil {
			out[db][scope] = map[string]AssessmentTiming{}
		}
		out[db][scope][test] = summariseTimings(list)
	}
	return out
}

// loadAssessmentTimings: all time (kept for callers of the first version).
func loadAssessmentTimings(repoRoot string) map[string]map[string]map[string]AssessmentTiming {
	return loadAssessmentTimingsWindow(repoRoot, 0)
}

// loadAssessmentTimingsRecent: the last 30 days.
func loadAssessmentTimingsRecent(repoRoot string) map[string]map[string]map[string]AssessmentTiming {
	return loadAssessmentTimingsWindow(repoRoot, float64(time.Now().Add(-timingWindowDays*24*time.Hour).Unix()))
}
