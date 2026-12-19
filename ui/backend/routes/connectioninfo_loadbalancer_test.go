package routes

import "testing"

func TestParseLoadBalancerAddress(t *testing.T) {
	for _, c := range []struct{ in, want string }{
		{"LoadBalancer a0e1cf48ac451418b8f51bc8bc214de0-382047335.eu-west-2.elb.amazonaws.com", "a0e1cf48ac451418b8f51bc8bc214de0-382047335.eu-west-2.elb.amazonaws.com"}, // AWS
		{"LoadBalancer  20.50.1.2", "20.50.1.2"}, // Azure / GCP: ip only
		{"LoadBalancer", ""},                     // address not given yet
		{"ClusterIP", ""},                        // local Kubernetes
		{"NodePort  ", ""},
		{"", ""}, // kubectl failed
	} {
		if got := parseLoadBalancerAddress(c.in); got != c.want {
			t.Errorf("%q -> %q, want %q", c.in, got, c.want)
		}
	}
}
