package ai

// search_status_service.go - RunShore 2 r5 phase 13. The Ask AI search status also says
// whether the embedding service (TEI) itself answers, whatever the index looks like, so the
// AI Search button can show "On" or "Off" truthfully. It only asks the service GET /info,
// the same question the runtime asks, and returns one of two fixed words. The address, port
// and any error text stay on the machine.

import (
	"io"
	"net/http"
	"strings"
	"time"
)

const (
	serviceOn  = "on"
	serviceOff = "off"
)

func probeEmbeddingService(baseURL string, timeout time.Duration) string {
	client := &http.Client{Timeout: timeout}
	resp, err := client.Get(strings.TrimRight(baseURL, "/") + "/info")
	if err != nil {
		return serviceOff
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 4096))
	if resp.StatusCode == http.StatusOK {
		return serviceOn
	}
	return serviceOff
}
