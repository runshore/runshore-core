package routes

import (
	"strings"
	"testing"
)

func TestWorkspaceInhouseOwner(t *testing.T) {
	if !dbActionAllowed(OwnerInhouse, "register") || !dbActionAllowed(OwnerInhouse, "import") || dbActionAllowed(OwnerInhouse, "workload") {
		t.Fatal("inhouse: read-only actions and import allowed, workload refused")
	}
	if dbContext(OwnerInhouse) != "INHOUSE" {
		t.Fatalf("context %q", dbContext(OwnerInhouse))
	}
	if dbActionAllowed(OwnerCustomer, "import") {
		t.Fatal("customer must not import")
	}
}

func TestWorkspaceScopeHTTP(t *testing.T) {
	r, _ := cdbServer(t)
	if w := cdbDo(r, "POST", "/api/v1/observe/customer-databases?workspace=inhouse", cdbGood); w.Code != 200 {
		t.Fatalf("add from inhouse: %d %s", w.Code, w.Body.String())
	}
	if w := cdbDo(r, "GET", "/api/v1/observe/customer-databases?workspace=inhouse", ""); !strings.Contains(w.Body.String(), `"owner":"inhouse"`) {
		t.Fatalf("inhouse list: %s", w.Body.String())
	}
	if w := cdbDo(r, "GET", "/api/v1/observe/customer-databases?workspace=customer", ""); strings.Contains(w.Body.String(), "acme-wordpress") {
		t.Fatalf("customer list must not show an inhouse database: %s", w.Body.String())
	}
	if w := cdbDo(r, "GET", "/api/v1/observe/customer-databases", ""); !strings.Contains(w.Body.String(), "acme-wordpress") {
		t.Fatalf("no workspace = all: %s", w.Body.String())
	}
	if w := cdbDo(r, "POST", "/api/v1/observe/customer-databases/acme-wordpress/test?workspace=customer", ""); w.Code != 403 || !strings.Contains(w.Body.String(), "Inhouse workspace") {
		t.Fatalf("customer acting on inhouse: %d %s", w.Code, w.Body.String())
	}
	if w := cdbDo(r, "POST", "/api/v1/observe/customer-databases/acme-wordpress/test?workspace=inhouse", ""); w.Code == 403 {
		t.Fatalf("inhouse acting on its own: %d %s", w.Code, w.Body.String())
	}
	if w := cdbDo(r, "DELETE", "/api/v1/observe/customer-databases/acme-wordpress?workspace=demo", ""); w.Code != 403 {
		t.Fatalf("demo removing inhouse: %d %s", w.Code, w.Body.String())
	}
	if w := cdbDo(r, "GET", "/api/v1/observe/customer-databases?workspace=nope", ""); w.Code != 400 {
		t.Fatalf("unknown workspace: %d", w.Code)
	}
}
