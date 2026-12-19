package routes

import "strings"

// dbplat-conninfo-loadbalancer
//
// On the clouds PMM (and Splunk, when exposed that way) sit behind their own
// cloud load balancer; the local port-forward (127.0.0.1) is only for local
// Kubernetes. CONNECTION INFO shows the load balancer address when the service
// is type LoadBalancer and has one, and keeps the local address otherwise.

// serviceLoadBalancerAddress returns the hostname (AWS) or IP (Azure, GCP) of a
// LoadBalancer service, or "" when the service is not one or has no address yet.
func serviceLoadBalancerAddress(contextName, namespace, service string) string {
	return parseLoadBalancerAddress(kubectlOutput(contextName,
		"get", "service", service, "-n", namespace, "-o",
		"jsonpath={.spec.type} {.status.loadBalancer.ingress[0].hostname} {.status.loadBalancer.ingress[0].ip}"))
}

// parseLoadBalancerAddress reads "<type> [hostname] [ip]".
func parseLoadBalancerAddress(out string) string {
	f := strings.Fields(out)
	if len(f) < 2 || f[0] != "LoadBalancer" {
		return ""
	}
	return f[1]
}
