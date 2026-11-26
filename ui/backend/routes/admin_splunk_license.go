package routes

// admin_splunk_license.go -- safe storage of the uploaded Splunk licence
// (V1 fix, 2026-10-07). Before: c.SaveUploadedFile wrote any upload
// straight onto the live path (no size or format check, no backup, mode
// 644), and observability/splunk/deploy/kubernetes/deploy.sh loads
// whatever is there in place of the trial licence.

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"os"
	"path/filepath"
	"time"
)

const maxSplunkLicenseBytes = 1 << 20 // 1 MB; real licences are a few KB

// validateSplunkLicense accepts only Splunk licence XML (<license>...).
func validateSplunkLicense(data []byte) error {
	trimmed := bytes.TrimSpace(bytes.TrimPrefix(data, []byte("\xef\xbb\xbf")))
	if len(trimmed) == 0 {
		return errors.New("file is empty")
	}
	if len(data) > maxSplunkLicenseBytes {
		return errors.New("file is larger than 1 MB -- not a Splunk licence")
	}
	lower := bytes.ToLower(trimmed)
	if !(bytes.HasPrefix(lower, []byte("<?xml")) || bytes.HasPrefix(lower, []byte("<license"))) ||
		!bytes.Contains(lower, []byte("<license")) || !bytes.Contains(lower, []byte("</license>")) {
		return errors.New("not a Splunk licence file (expected <license>...</license> XML)")
	}
	return nil
}

// storeSplunkLicense validates the upload, writes it atomically with mode
// 600 and keeps any previous licence as <path>.bak-<timestamp>.
// Returns the HTTP status to use on error.
func storeSplunkLicense(fh *multipart.FileHeader, destPath string) (int, error) {
	if fh.Size > maxSplunkLicenseBytes {
		return http.StatusBadRequest, errors.New("file is larger than 1 MB -- not a Splunk licence")
	}
	f, err := fh.Open()
	if err != nil {
		return http.StatusBadRequest, fmt.Errorf("cannot read upload: %w", err)
	}
	defer f.Close()
	data, err := io.ReadAll(io.LimitReader(f, maxSplunkLicenseBytes+1))
	if err != nil {
		return http.StatusBadRequest, fmt.Errorf("cannot read upload: %w", err)
	}
	if err := validateSplunkLicense(data); err != nil {
		return http.StatusBadRequest, err
	}
	return writeLicenseAtomically(data, destPath)
}

func writeLicenseAtomically(data []byte, destPath string) (int, error) {
	if err := os.MkdirAll(filepath.Dir(destPath), 0o700); err != nil {
		return http.StatusInternalServerError, err
	}
	tmp := destPath + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return http.StatusInternalServerError, err
	}
	backup := ""
	if _, err := os.Stat(destPath); err == nil {
		backup = destPath + ".bak-" + time.Now().Format("20060102_150405")
		if err := os.Rename(destPath, backup); err != nil {
			os.Remove(tmp)
			return http.StatusInternalServerError, err
		}
	}
	if err := os.Rename(tmp, destPath); err != nil {
		if backup != "" {
			_ = os.Rename(backup, destPath)
		}
		os.Remove(tmp)
		return http.StatusInternalServerError, err
	}
	_ = os.Chmod(destPath, 0o600)
	return http.StatusOK, nil
}
