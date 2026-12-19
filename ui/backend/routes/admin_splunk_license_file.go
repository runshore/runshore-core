package routes

// admin_splunk_license_file.go -- tells the ADMIN panel whether a Splunk
// licence file has been uploaded, and when. The next Splunk deploy uses it;
// without it Splunk runs its 60-day trial. The file's content is never sent.

import (
	"os"
	"path/filepath"

	"database-assessment-platform/execution"
)

type splunkLicenseFile struct {
	Uploaded   bool   `json:"uploaded"`
	UploadedAt string `json:"uploaded_at,omitempty"`
}

// splunkLicenseFileAt reports on the licence file at path.
func splunkLicenseFileAt(path string) splunkLicenseFile {
	st, err := os.Stat(path)
	if err != nil || !st.Mode().IsRegular() || st.Size() == 0 {
		return splunkLicenseFile{}
	}
	return splunkLicenseFile{Uploaded: true, UploadedAt: st.ModTime().Format("2006-01-02 15:04")}
}

// splunkLicenseFileInfo reports on the file the upload endpoint writes.
func splunkLicenseFileInfo() splunkLicenseFile {
	root, err := execution.RepositoryRoot()
	if err != nil {
		return splunkLicenseFile{}
	}
	return splunkLicenseFileAt(filepath.Join(root, "shared", "secrets", "runtime", "splunk_enterprise.lic"))
}
