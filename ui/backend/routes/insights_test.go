package routes

// insights_test.go (dbplat-insights)

import "testing"

func TestInsightsCommandOnlyFixedValues(t *testing.T) {
	got, err := insightsCommand("mysql", "Kubernetes")
	if err != nil || got != "bash platform/lib/insights.sh mysql kubernetes" {
		t.Fatalf("got %q, %v", got, err)
	}
	for _, bad := range [][2]string{{"oracle", "kubernetes"}, {"mysql", "moon"}, {"mysql; rm -rf /", "kubernetes"}, {"mysql", "aws && x"}} {
		if _, err := insightsCommand(bad[0], bad[1]); err == nil {
			t.Fatalf("accepted %q %q", bad[0], bad[1])
		}
	}
}
