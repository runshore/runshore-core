package main

import "testing"

func TestMoveSelection2D(t *testing.T) {
	tests := []struct {
		name    string
		current int
		dx      int
		dy      int
		columns int
		count   int
		want    int
	}{
		{
			name:    "dashboard down",
			current: 0,
			dx:      0,
			dy:      1,
			columns: 2,
			count:   4,
			want:    2,
		},
		{
			name:    "dashboard right",
			current: 0,
			dx:      1,
			dy:      0,
			columns: 2,
			count:   4,
			want:    1,
		},
		{
			name:    "dashboard left clamp",
			current: 0,
			dx:      -1,
			dy:      0,
			columns: 2,
			count:   4,
			want:    0,
		},
		{
			name:    "environment aws down",
			current: 2,
			dx:      0,
			dy:      1,
			columns: 3,
			count:   5,
			want:    4,
		},
		{
			name:    "environment azure down clamps",
			current: 3,
			dx:      0,
			dy:      1,
			columns: 3,
			count:   5,
			want:    3,
		},
		{
			name:    "environment gcp up",
			current: 4,
			dx:      0,
			dy:      -1,
			columns: 3,
			count:   5,
			want:    1,
		},
		{
			name:    "empty selection",
			current: 0,
			dx:      1,
			dy:      0,
			columns: 2,
			count:   0,
			want:    0,
		},
		{
			name:    "negative current clamps",
			current: -10,
			dx:      0,
			dy:      0,
			columns: 2,
			count:   5,
			want:    0,
		},
		{
			name:    "current beyond count clamps",
			current: 99,
			dx:      0,
			dy:      0,
			columns: 2,
			count:   5,
			want:    4,
		},
		{
			name:    "zero columns uses count",
			current: 0,
			dx:      1,
			dy:      0,
			columns: 0,
			count:   5,
			want:    1,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got := moveSelection2D(
				tt.current,
				tt.dx,
				tt.dy,
				tt.columns,
				tt.count,
			)

			if got != tt.want {
				t.Fatalf(
					"moveSelection2D(%d, %d, %d, %d, %d) = %d, want %d",
					tt.current,
					tt.dx,
					tt.dy,
					tt.columns,
					tt.count,
					got,
					tt.want,
				)
			}
		})
	}
}

func TestProviderIndex(t *testing.T) {
	tests := map[string]int{
		"docker":     0, // hidden scope: falls back to the first tile (Kubernetes)
		"kubernetes": 0,
		"aws":        1,
		"azure":      2,
		"gcp":        3,
		"unknown":    0,
	}

	for provider, want := range tests {
		t.Run(provider, func(t *testing.T) {
			got := providerIndex(provider)

			if got != want {
				t.Fatalf(
					"providerIndex(%q) = %d, want %d",
					provider,
					got,
					want,
				)
			}
		})
	}
}

func TestPlatformIdentity(t *testing.T) {
	tests := map[string][2]string{
		"docker":     {"local", "docker"},
		"kubernetes": {"local", "kubernetes"},
		"aws":        {"aws", "eks"},
		"azure":      {"azure", "aks"},
		"gcp":        {"gcp", "gke"},
	}

	for scope, want := range tests {
		t.Run(scope, func(t *testing.T) {
			provider, platform := platformIdentity(scope)

			if provider != want[0] || platform != want[1] {
				t.Fatalf(
					"platformIdentity(%q) = (%q,%q), want (%q,%q)",
					scope,
					provider,
					platform,
					want[0],
					want[1],
				)
			}
		})
	}
}

func TestCleanSelectableItems(t *testing.T) {
	input := []string{
		" eu-west-1 ",
		"",
		"eu-west-2",
		"  ",
	}

	want := []string{
		"eu-west-1",
		"eu-west-2",
	}

	got := cleanSelectableItems(input)

	if len(got) != len(want) {
		t.Fatalf(
			"cleanSelectableItems() returned %d items, want %d",
			len(got),
			len(want),
		)
	}

	for i := range want {
		if got[i] != want[i] {
			t.Fatalf(
				"cleanSelectableItems()[%d] = %q, want %q",
				i,
				got[i],
				want[i],
			)
		}
	}
}

func TestSafeEnvValue(t *testing.T) {
	valid := []string{
		"eu-west-2",
		"project_123",
		"https://example.invalid/path",
		"foo.bar",
	}

	invalid := []string{
		"",
		" ",
		"foo bar",
		"foo;bar",
		"foo=bar",
	}

	for _, value := range valid {
		if !isSafeEnvValue(value) {
			t.Fatalf(
				"isSafeEnvValue(%q) = false, want true",
				value,
			)
		}
	}

	for _, value := range invalid {
		if isSafeEnvValue(value) {
			t.Fatalf(
				"isSafeEnvValue(%q) = true, want false",
				value,
			)
		}
	}
}
