package routes

import "testing"

func TestBuildExecCommand(t *testing.T) {
	cases := []struct {
		name, template, placeholder, pod, want string
	}{
		{"no placeholder leaves command unchanged",
			"kubectl exec -it pxc-db-pxc-0 -n mysql -- mysql -uroot -p", "", "minio-66bdfbf878-m4c5s",
			"kubectl exec -it pxc-db-pxc-0 -n mysql -- mysql -uroot -p"},
		{"placeholder is substituted",
			"kubectl exec -it <mysql-pod> -n mysql -- bash", "<mysql-pod>", "pxc-db-pxc-0",
			"kubectl exec -it pxc-db-pxc-0 -n mysql -- bash"},
		{"placeholder absent from template leaves it unchanged",
			"kubectl exec -it x -n y -- bash", "<pod>", "z",
			"kubectl exec -it x -n y -- bash"},
	}
	for _, tc := range cases {
		if got := buildExecCommand(tc.template, tc.placeholder, tc.pod); got != tc.want {
			t.Errorf("%s: got %q, want %q", tc.name, got, tc.want)
		}
	}
}
