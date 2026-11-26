package main

import (
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
)

func TestListenAddrsDefaultIsLoopbackOnly(t *testing.T) {
	t.Setenv("BACKEND_LISTEN", "")
	for _, a := range listenAddrs() {
		if a != "127.0.0.1:8080" && a != "[::1]:8080" {
			t.Fatalf("default listen address %q is not loopback", a)
		}
	}
}

func TestListenAddrsOverride(t *testing.T) {
	t.Setenv("BACKEND_LISTEN", " 0.0.0.0:8080 ")
	if got := listenAddrs(); len(got) != 1 || got[0] != "0.0.0.0:8080" {
		t.Fatalf("override not honoured: %v", got)
	}
}

func corsProbe(t *testing.T, origin string) string {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(corsMiddleware())
	r.GET("/x", func(c *gin.Context) { c.String(200, "ok") })
	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, "/x", nil)
	if origin != "" {
		req.Header.Set("Origin", origin)
	}
	r.ServeHTTP(w, req)
	return w.Header().Get("Access-Control-Allow-Origin") + "|" + http.StatusText(w.Code)
}

func TestCORSAllowsPlatformUI(t *testing.T) {
	t.Setenv("BACKEND_CORS_ORIGINS", "")
	if got := corsProbe(t, "http://localhost:5173"); got != "http://localhost:5173|OK" {
		t.Fatalf("UI origin rejected: %s", got)
	}
}

func TestCORSRejectsOtherOrigins(t *testing.T) {
	t.Setenv("BACKEND_CORS_ORIGINS", "")
	if got := corsProbe(t, "https://evil.example"); got == "https://evil.example|OK" || got == "*|OK" {
		t.Fatalf("foreign origin allowed: %s", got)
	}
}

func TestNoOriginStillWorks(t *testing.T) {
	if got := corsProbe(t, ""); got != "|OK" {
		t.Fatalf("server-side call (no Origin) broken: %s", got)
	}
}
