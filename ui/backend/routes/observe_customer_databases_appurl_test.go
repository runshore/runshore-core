package routes

// runshore-cdb-appurl-v1: the customer's application address is optional, checked, kept by Edit.

import "testing"

func TestCustomerDBAppURLValidation(t *testing.T) {
	for _, ok := range []string{"", "http://192.0.2.10:8188", "https://shop.example.com/admin/"} {
		if p := validateCustomerAppURL(ok); p != "" {
			t.Errorf("%q refused: %s", ok, p)
		}
	}
	for _, bad := range []string{"192.0.2.10:8188", "ftp://192.0.2.10/", "javascript:alert(1)", "http://user:pw@192.0.2.10/", "http://", "http://a b/"} {
		if validateCustomerAppURL(bad) == "" {
			t.Errorf("%q accepted", bad)
		}
	}
}

func TestCustomerDBAppURLEdit(t *testing.T) {
	rec := customerDB{Customer: "acme", Name: "acme-mysql", Engine: "mysql", Direction: "pull", Location: "another",
		Host: "192.0.2.10", Port: 3307, User: "runshore_monitor", Owner: OwnerCustomer}
	e := customerDBEdit{Customer: "acme", Location: "another", Host: "192.0.2.10", Port: 3307, User: "runshore_monitor",
		AppURL: " http://192.0.2.10:8188 "}
	out, problem := applyCustomerDBEdit(rec, e)
	if problem != "" || out.AppURL != "http://192.0.2.10:8188" {
		t.Fatalf("edit: problem %q, appUrl %q", problem, out.AppURL)
	}
	e.AppURL = "ftp://192.0.2.10/"
	if _, problem := applyCustomerDBEdit(rec, e); problem == "" {
		t.Fatal("an ftp:// application URL was accepted")
	}
}
