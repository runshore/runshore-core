package routes

import (
	"strings"
	"testing"
)

// dbplat-admin-pair-rotation: a key rotation changes BOTH halves of the AWS pair.
// Each new half fails against the OLD stored partner; the second save must check
// the new pair together and save both. Bad values must never be saved.

func fakeAWSGroup(goodID, goodSecret string) credentialGroup {
	return credentialGroup{
		Name: "aws-test",
		Keys: []string{"AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY"},
		validateAll: func(v map[string]string) (bool, string) {
			if v["AWS_ACCESS_KEY_ID"] == goodID && v["AWS_SECRET_ACCESS_KEY"] == goodSecret {
				return true, "verified"
			}
			return false, "AWS rejected these credentials"
		},
	}
}

func resetPending() {
	pendingGroupMu.Lock()
	pendingGroupValues = map[string]map[string]string{}
	pendingGroupMu.Unlock()
}

const (
	oldID  = "AKIA" + "OLDOLDOLDOLDNOEI"
	oldSec = "oldsecretoldsecretoldsecretoldsecretdwLq"
	newID  = "AKIA" + "3NEWNEWNEWNEWKLQ"
	newSec = "newsecretnewsecretnewsecretnewsecretABCD"
)

func TestRotationIDFirstThenSecret(t *testing.T) {
	resetPending()
	g := fakeAWSGroup(newID, newSec)
	cur := map[string]string{"AWS_ACCESS_KEY_ID": oldID, "AWS_SECRET_ACCESS_KEY": oldSec}

	r1 := resolveGroupSave(g, cur, "AWS_ACCESS_KEY_ID", newID)
	if r1.OK || !r1.Pending {
		t.Fatalf("new ID with old secret: want pending, got %+v", r1)
	}
	if !strings.Contains(r1.Reason, "now save the new") {
		t.Errorf("pending reason should say what to do next: %q", r1.Reason)
	}
	r2 := resolveGroupSave(g, cur, "AWS_SECRET_ACCESS_KEY", newSec)
	if !r2.OK || r2.Commit["AWS_ACCESS_KEY_ID"] != newID || r2.Commit["AWS_SECRET_ACCESS_KEY"] != newSec {
		t.Fatalf("second half: want both saved together, got %+v", r2)
	}
	if len(pendingGroupValues["aws-test"]) != 0 {
		t.Errorf("pending not cleared after success")
	}
}

func TestRotationSecretFirstThenID(t *testing.T) {
	resetPending()
	g := fakeAWSGroup(newID, newSec)
	cur := map[string]string{"AWS_ACCESS_KEY_ID": oldID, "AWS_SECRET_ACCESS_KEY": oldSec}
	if r := resolveGroupSave(g, cur, "AWS_SECRET_ACCESS_KEY", newSec); r.OK || !r.Pending {
		t.Fatalf("new secret with old ID: want pending, got %+v", r)
	}
	r := resolveGroupSave(g, cur, "AWS_ACCESS_KEY_ID", newID)
	if !r.OK || len(r.Commit) != 2 {
		t.Fatalf("want both saved, got %+v", r)
	}
}

func TestSingleFieldUpdateStillWorks(t *testing.T) {
	resetPending()
	// only the secret changes; the stored ID is already the right one
	g := fakeAWSGroup(newID, newSec)
	cur := map[string]string{"AWS_ACCESS_KEY_ID": newID, "AWS_SECRET_ACCESS_KEY": oldSec}
	r := resolveGroupSave(g, cur, "AWS_SECRET_ACCESS_KEY", newSec)
	if !r.OK || len(r.Commit) != 1 || r.Commit["AWS_SECRET_ACCESS_KEY"] != newSec {
		t.Fatalf("single update: want one value saved, got %+v", r)
	}
}

func TestBadPairNeverSaved(t *testing.T) {
	resetPending()
	g := fakeAWSGroup(newID, newSec)
	cur := map[string]string{"AWS_ACCESS_KEY_ID": oldID, "AWS_SECRET_ACCESS_KEY": oldSec}
	resolveGroupSave(g, cur, "AWS_ACCESS_KEY_ID", newID)
	r := resolveGroupSave(g, cur, "AWS_SECRET_ACCESS_KEY", "wrongsecretwrongsecretwrongsecretwrong1")
	if r.OK || len(r.Commit) != 0 {
		t.Fatalf("wrong secret must not be saved, got %+v", r)
	}
	// and a typo'd ID after that still does not save anything
	r = resolveGroupSave(g, cur, "AWS_ACCESS_KEY_ID", "AKIA"+"TYPOTYPOTYPOTYPO")
	if r.OK {
		t.Fatalf("typo ID must not be saved, got %+v", r)
	}
	// correcting the secret now pairs with the most recent pending ID (the typo) -> still refused
	r = resolveGroupSave(g, cur, "AWS_SECRET_ACCESS_KEY", newSec)
	if r.OK {
		t.Fatalf("new secret paired with a typo ID must not be saved, got %+v", r)
	}
	// re-entering the right ID completes the pair
	r = resolveGroupSave(g, cur, "AWS_ACCESS_KEY_ID", newID)
	if !r.OK || len(r.Commit) != 2 {
		t.Fatalf("right ID after corrections: want both saved, got %+v", r)
	}
}

func TestFirstTimeEntryFormatOnly(t *testing.T) {
	resetPending()
	g := fakeAWSGroup(newID, newSec)
	r := resolveGroupSave(g, map[string]string{}, "AWS_ACCESS_KEY_ID", newID)
	if !r.OK || !strings.Contains(r.Reason, "format-checked") {
		t.Fatalf("first-time single entry should save format-checked, got %+v", r)
	}
}

func TestPendingNeverInSecretsEnvOrAPI(t *testing.T) {
	resetPending()
	g := fakeAWSGroup(newID, newSec)
	cur := map[string]string{"AWS_ACCESS_KEY_ID": oldID, "AWS_SECRET_ACCESS_KEY": oldSec}
	r := resolveGroupSave(g, cur, "AWS_SECRET_ACCESS_KEY", newSec)
	if len(r.Commit) != 0 {
		t.Fatalf("pending result must commit nothing")
	}
	if strings.Contains(r.Reason, newSec) {
		t.Fatalf("reason must never contain the value")
	}
	if cur["AWS_SECRET_ACCESS_KEY"] != oldSec {
		t.Fatalf("current map must not be changed by a pending save")
	}
}
