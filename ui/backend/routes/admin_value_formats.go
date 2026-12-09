package routes

// admin_value_formats.go -- format checks for ADMIN values, using the same
// rules as the deploy guards (platform/lib/deploy_identity_guard.sh), so a
// value the deploy would refuse is refused when it is saved. Applies to every
// cloud: AWS region, Azure storage account, GCP project and backup bucket.

import (
	"regexp"
	"strings"
)

var (
	awsRegionRe       = regexp.MustCompile(`^[a-z]{2}(-gov)?-[a-z]+-[0-9]$`)
	azureStorageAccRe = regexp.MustCompile(`^[a-z0-9]{3,24}$`)
	gcpProjectRe      = regexp.MustCompile(`^[a-z][a-z0-9-]{4,28}[a-z0-9]$`)
	gcsBucketRe       = regexp.MustCompile(`^[a-z0-9][a-z0-9._-]{1,61}[a-z0-9]$`)
	azureLocationRe   = regexp.MustCompile(`^[a-z][a-z0-9]{2,30}$`)
	gcpRegionRe       = regexp.MustCompile(`^[a-z]+-[a-z]+[0-9]{1,2}$`)
)

// unsafeValueChars cannot be stored in secrets.env as written: the file is
// read with "source", so these change or break what the scripts get
// (dbplat-admin-safe-values). Seen 27 Oct: an Anthropic key pasted with a
// label and spaces ("... key: ...") made every DEPLOY fail with
// "secrets.env: line 4: key: command not found".
const unsafeValueChars = "\"'`$\\;&|<>()"

// checkStorableValue is applied to every ADMIN value (after trimming the
// spaces and line breaks around it) before anything is saved.
func checkStorableValue(value string) (bool, string) {
	switch {
	case strings.ContainsAny(value, "\r\n\x00"):
		return false, "must be on one line -- paste only the value itself"
	case strings.ContainsAny(value, " \t"):
		return false, "contains a space -- paste only the value itself (for example the key, without a label in front of it)"
	case strings.ContainsAny(value, unsafeValueChars):
		return false, "contains a character the settings file cannot store safely ( \" ' ` $ \\ ; & | < > ( ) ) -- use a value without it"
	}
	return true, ""
}

// checkValueFormat returns checked=false for keys without a format rule.
func checkValueFormat(key, value string) (ok bool, reason string, checked bool) {
	v := strings.TrimSpace(value)
	switch key {
	case "ANTHROPIC_API_KEY": // dbplat-admin-safe-values
		return strings.HasPrefix(v, "sk-ant-"), "doesn't look like an Anthropic API key (it starts with sk-ant-)", true
	case "ANTHROPIC_MODEL": // runshore-setup-checklist-v1
		return strings.Contains(strings.ToLower(v), "claude"), "doesn't look like a Claude model name (for example claude-sonnet-5-5)", true
	case "AWS_REGION":
		return awsRegionRe.MatchString(v), "not a valid AWS region (for example eu-west-2)", true
	case "POSTGRES_AZURE_STORAGE_ACCOUNT":
		return azureStorageAccRe.MatchString(v), "not a valid Azure storage account name (3-24 lowercase letters and digits)", true
	case "AZURE_LOCATION":
		return azureLocationRe.MatchString(v), "not a valid Azure region name (lowercase, no spaces, for example uksouth)", true
	case "GCP_REGION":
		return gcpRegionRe.MatchString(v), "not a valid Google Cloud region (for example europe-west1; a zone like europe-west1-b is not a region)", true
	case "GCP_PROJECT":
		return gcpProjectRe.MatchString(v), "not a valid Google Cloud project ID (for example my-project-123)", true
	case "POSTGRES_GCP_BACKUP_BUCKET":
		return !strings.HasPrefix(v, "gs://") && gcsBucketRe.MatchString(v),
			"not a valid Cloud Storage bucket name (3-63 lowercase letters, digits, - _ . ; without gs://)", true
	}
	return true, "", false
}
