package routes

import (
	"io"
	"net/http"
	"os"
	"strconv"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
)

// RegisterLogs wires the platform deploy/destroy log endpoints.
func RegisterLogs(r *gin.Engine) {

	r.GET("/api/v1/logs/latest", func(c *gin.Context) {
		repoRoot, err := os.Getwd()
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
			return
		}
		repoRoot = strings.TrimSuffix(repoRoot, "/ui/backend")
		repoRoot = strings.TrimSuffix(repoRoot, "ui/backend")

		logDir := repoRoot + "/runtime/logs/platform"
		kind := c.DefaultQuery("kind", "deploy") // deploy | destroy — matches the scripts' own filename prefixes

		entries, err := os.ReadDir(logDir)
		if err != nil {
			c.JSON(http.StatusOK, gin.H{
				"file": "",
				"note": "No platform log directory yet — nothing has run through platform/cloud/*/bootstrap/*.sh in this checkout.",
			})
			return
		}

		prefix := kind + "_platform_"
		var latestName string
		var latestModTime time.Time
		for _, e := range entries {
			if e.IsDir() || !strings.HasPrefix(e.Name(), prefix) {
				continue
			}
			info, statErr := e.Info()
			if statErr != nil {
				continue
			}
			if latestName == "" || info.ModTime().After(latestModTime) {
				latestName = e.Name()
				latestModTime = info.ModTime()
			}
		}

		if latestName == "" {
			c.JSON(http.StatusOK, gin.H{"file": "", "note": "No " + kind + " log found yet."})
			return
		}

		c.JSON(http.StatusOK, gin.H{"file": latestName})
	})

	r.GET("/api/v1/logs/tail", func(c *gin.Context) {
		repoRoot, err := os.Getwd()
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
			return
		}
		repoRoot = strings.TrimSuffix(repoRoot, "/ui/backend")
		repoRoot = strings.TrimSuffix(repoRoot, "ui/backend")

		logDir := repoRoot + "/runtime/logs/platform"
		file := c.Query("file")

		// Guard against path traversal — bare filename only, matching the
		// known pattern. Never accept anything containing a path separator.
		if file == "" || strings.ContainsAny(file, "/\\") || !strings.HasSuffix(file, ".log") {
			c.JSON(http.StatusBadRequest, gin.H{"error": "invalid file"})
			return
		}

		fullPath := logDir + "/" + file
		info, statErr := os.Stat(fullPath)
		if statErr != nil {
			c.JSON(http.StatusNotFound, gin.H{"error": "log file not found"})
			return
		}

		offset, _ := strconv.ParseInt(c.DefaultQuery("offset", "0"), 10, 64)
		if offset < 0 || offset > info.Size() {
			offset = 0
		}

		f, openErr := os.Open(fullPath)
		if openErr != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": openErr.Error()})
			return
		}
		defer f.Close()

		if _, seekErr := f.Seek(offset, io.SeekStart); seekErr != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": seekErr.Error()})
			return
		}

		content, readErr := io.ReadAll(f)
		if readErr != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": readErr.Error()})
			return
		}

		c.JSON(http.StatusOK, gin.H{
			"content":   string(content),
			"newOffset": info.Size(),
		})
	})
}
