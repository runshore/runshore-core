package routes

import (
	"bufio"
	"compress/gzip"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"mime"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
)

const (
	customerDatabaseBackupDir     = "shared/runtime/observe/backups"
	customerDatabaseBackupRunner  = "observability/backup/customer_database_backup.sh"
	customerDatabaseBackupTimeout = 2 * time.Hour
)

var customerDatabaseBackupIDPattern = regexp.MustCompile(`^[0-9]{8}T[0-9]{6}Z-[a-f0-9]{16}$`)

type customerDatabaseBackupRequest struct {
	User     string `json:"user"`
	Password string `json:"password"`
	Database string `json:"database,omitempty"`
}

type customerDatabaseBackupArtifact struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Engine      string `json:"engine"`
	File        string `json:"file"`
	Size        int64  `json:"size"`
	SHA256      string `json:"sha256"`
	CreatedAt   string `json:"createdAt"`
	StoragePath string `json:"storagePath"`
	Database    string `json:"database,omitempty"`
}

type customerBackupTailBuffer struct {
	limit int
	data  []byte
}

func (b *customerBackupTailBuffer) Write(p []byte) (int, error) {
	n := len(p)
	if b.limit <= 0 {
		return n, nil
	}
	if len(p) >= b.limit {
		b.data = append(b.data[:0], p[len(p)-b.limit:]...)
		return n, nil
	}
	b.data = append(b.data, p...)
	if len(b.data) > b.limit {
		b.data = append(b.data[:0], b.data[len(b.data)-b.limit:]...)
	}
	return n, nil
}

func (b *customerBackupTailBuffer) String() string { return strings.TrimSpace(string(b.data)) }

func customerBackupExtension(engine string) (string, bool) {
	switch strings.ToLower(engine) {
	case "mysql":
		return ".sql.gz", true
	case "postgresql":
		return ".dump", true
	case "mongodb":
		return ".archive.gz", true
	default:
		return "", false
	}
}

func customerBackupDirectory(root, name string, create bool) (string, error) {
	if !customerDBNamePattern.MatchString(name) {
		return "", errors.New("invalid customer database name")
	}
	dir := filepath.Join(root, customerDatabaseBackupDir, name)
	if create {
		if err := os.MkdirAll(dir, 0700); err != nil {
			return "", err
		}
	}
	info, err := os.Lstat(dir)
	if err != nil {
		return "", err
	}
	if info.Mode()&os.ModeSymlink != 0 || !info.IsDir() {
		return "", errors.New("backup directory is not a private directory")
	}
	if create {
		if err := os.Chmod(dir, 0700); err != nil {
			return "", err
		}
	}
	return dir, nil
}

// customerBackupTarget deliberately permits only CUSTOMER-owned records and requires
// an explicit CUSTOMER workspace. Backup credentials are supplied once per request;
// they are never written to the OBSERVE monitoring secret or the backup manifest.
func customerBackupTarget(c *gin.Context) (string, *customerDB, bool) {
	if c.Query("workspace") != "customer" {
		c.JSON(http.StatusForbidden, gin.H{"error": "Customer backup requires workspace=customer."})
		return "", nil, false
	}
	name := c.Param("name")
	if !customerDBNamePattern.MatchString(name) {
		c.JSON(http.StatusBadRequest, gin.H{"error": "Invalid customer database name."})
		return "", nil, false
	}
	root, err := customerDBRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
		return "", nil, false
	}

	customerDBMu.Lock()
	list, err := loadCustomerDBs(root)
	customerDBMu.Unlock()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "customer database registry could not be read"})
		return "", nil, false
	}
	for i := range list {
		if list[i].Name != name {
			continue
		}
		if normaliseDBOwner(list[i].Owner) != OwnerCustomer {
			c.JSON(http.StatusForbidden, gin.H{"error": "Backup is available only for CUSTOMER-owned LIVE databases."})
			return "", nil, false
		}
		if workspaceRefused(c, name, list[i].Owner) {
			return "", nil, false
		}
		return root, &list[i], true
	}
	c.JSON(http.StatusNotFound, gin.H{"error": "No customer database called " + name + "."})
	return "", nil, false
}

// validateCustomerMySQLBackup rejects a syntactically valid gzip stream that
// contains no table or view definitions. Read all the way to EOF so gzip's
// trailer checksum is verified before the file can be published as a backup.
func validateCustomerMySQLBackup(src io.Reader) error {
	gz, err := gzip.NewReader(src)
	if err != nil {
		return fmt.Errorf("MySQL backup is not a valid gzip stream: %w", err)
	}
	defer gz.Close()

	reader := bufio.NewReaderSize(gz, 64*1024)
	foundSchema := false
	for {
		prefix := make([]byte, 0, 256)
		var readErr error
		for {
			var fragment []byte
			fragment, readErr = reader.ReadSlice('\n')
			if remaining := 256 - len(prefix); remaining > 0 {
				if len(fragment) > remaining {
					fragment = fragment[:remaining]
				}
				prefix = append(prefix, fragment...)
			}
			if errors.Is(readErr, bufio.ErrBufferFull) {
				continue
			}
			break
		}
		if readErr != nil && !errors.Is(readErr, io.EOF) {
			return fmt.Errorf("could not read MySQL dump: %w", readErr)
		}
		line := strings.ToUpper(strings.TrimSpace(string(prefix)))
		if strings.HasPrefix(line, "CREATE TABLE ") || strings.HasPrefix(line, "CREATE VIEW ") {
			foundSchema = true
		}
		if errors.Is(readErr, io.EOF) {
			break
		}
	}
	if !foundSchema {
		return errors.New("mysqldump returned success but exported no database tables or views; check the selected schema and the backup account's SELECT/SHOW VIEW privileges")
	}
	return nil
}

func customerDatabaseBackupHandler(c *gin.Context) {
	c.Header("Cache-Control", "no-store")
	root, rec, ok := customerBackupTarget(c)
	if !ok {
		return
	}
	if strings.EqualFold(rec.Engine, "sybase") {
		c.JSON(http.StatusNotImplemented, gin.H{"error": "SAP ASE customer backup requires a configured Backup Server and dump device; it is not available through the client-streaming backup path."})
		return
	}
	if _, supported := customerBackupExtension(rec.Engine); !supported {
		c.JSON(http.StatusNotImplemented, gin.H{"error": "Customer backup is not implemented for this database engine."})
		return
	}

	c.Request.Body = http.MaxBytesReader(c.Writer, c.Request.Body, 64*1024)
	var input customerDatabaseBackupRequest
	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "Provide a backup account username and password."})
		return
	}
	input.User = strings.TrimSpace(input.User)
	if !customerDBUserPattern.MatchString(input.User) {
		c.JSON(http.StatusBadRequest, gin.H{"error": "Invalid backup account username."})
		return
	}
	if strings.EqualFold(input.User, strings.TrimSpace(rec.User)) {
		c.JSON(http.StatusBadRequest, gin.H{"error": "Use a dedicated backup account; the registered monitoring account is not accepted."})
		return
	}
	if input.Password == "" || len(input.Password) > 4096 || strings.ContainsAny(input.Password, "\x00\r\n") {
		c.JSON(http.StatusBadRequest, gin.H{"error": "Backup password is empty, too long, or contains a line break."})
		return
	}
	backupDatabase := rec.Database
	if strings.EqualFold(rec.Engine, "mysql") {
		input.Database = strings.TrimSpace(input.Database)
		if !customerDBDatabasePattern.MatchString(input.Database) {
			c.JSON(http.StatusBadRequest, gin.H{"error": "Enter one valid MySQL database/schema name for this backup."})
			return
		}
		backupDatabase = input.Database
	}

	dir, err := customerBackupDirectory(root, rec.Name, true)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not prepare private backup storage."})
		return
	}
	ext, _ := customerBackupExtension(rec.Engine)
	var random [8]byte
	if _, err := rand.Read(random[:]); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not allocate a backup identifier."})
		return
	}
	id := time.Now().UTC().Format("20060102T150405Z") + "-" + hex.EncodeToString(random[:])
	finalName := id + ext
	finalPath := filepath.Join(dir, finalName)
	tmp, err := os.CreateTemp(dir, "."+id+".partial")
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not create the backup file."})
		return
	}
	tmpPath := tmp.Name()
	published := false
	defer func() {
		_ = os.Remove(tmpPath)
		if !published {
			_ = os.Remove(finalPath)
		}
	}()
	if err := tmp.Chmod(0600); err != nil {
		_ = tmp.Close()
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not secure the backup file."})
		return
	}

	script := filepath.Join(root, customerDatabaseBackupRunner)
	if _, err := os.Stat(script); err != nil {
		_ = tmp.Close()
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Customer backup runner is not installed."})
		return
	}
	ctx, cancel := context.WithTimeout(c.Request.Context(), customerDatabaseBackupTimeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, "bash", script, strings.ToLower(rec.Engine))
	cmd.Dir = root
	cmd.Env = append(os.Environ(),
		"CDB_NAME="+rec.Name,
		"CDB_CUSTOMER="+rec.Customer,
		"CDB_LOCATION="+rec.Location,
		"CDB_HOST="+rec.Host,
		"CDB_PORT="+fmt.Sprintf("%d", rec.Port),
		"CDB_DATABASE="+backupDatabase,
		"CDB_BACKUP_USER="+input.User,
		"CDB_OWNER=customer",
	)
	hash := sha256.New()
	cmd.Stdout = io.MultiWriter(tmp, hash)
	stderr := &customerBackupTailBuffer{limit: 16 * 1024}
	cmd.Stderr = stderr
	cmd.Stdin = strings.NewReader(input.Password + "\n")
	input.Password = ""
	if err := cmd.Run(); err != nil {
		_ = tmp.Close()
		message := stderr.String()
		if ctx.Err() == context.DeadlineExceeded {
			c.JSON(http.StatusGatewayTimeout, gin.H{"error": "Customer backup exceeded its two-hour execution limit."})
			return
		}
		if message == "" {
			message = "backup client failed; inspect the backend log"
		}
		c.JSON(http.StatusBadGateway, gin.H{"error": "Customer backup failed: " + message})
		return
	}
	if strings.EqualFold(rec.Engine, "mysql") {
		if _, err := tmp.Seek(0, io.SeekStart); err != nil {
			_ = tmp.Close()
			c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not rewind the completed MySQL backup for validation."})
			return
		}
		if err := validateCustomerMySQLBackup(tmp); err != nil {
			_ = tmp.Close()
			c.JSON(http.StatusBadGateway, gin.H{"error": "MySQL backup rejected: " + err.Error()})
			return
		}
		if _, err := tmp.Seek(0, io.SeekEnd); err != nil {
			_ = tmp.Close()
			c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not seek to the end of the validated MySQL backup."})
			return
		}
	}
	if err := tmp.Sync(); err != nil {
		_ = tmp.Close()
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not flush the backup file to storage."})
		return
	}
	info, err := tmp.Stat()
	if err != nil {
		_ = tmp.Close()
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not inspect the completed backup file."})
		return
	}
	if info.Size() == 0 {
		_ = tmp.Close()
		c.JSON(http.StatusBadGateway, gin.H{"error": "Backup command completed but produced an empty file."})
		return
	}
	if err := tmp.Close(); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not close the completed backup file."})
		return
	}
	if err := os.Rename(tmpPath, finalPath); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not publish the completed backup file."})
		return
	}

	artifact := customerDatabaseBackupArtifact{
		ID: id, Name: rec.Name, Engine: strings.ToLower(rec.Engine), File: finalName,
		Size: info.Size(), SHA256: hex.EncodeToString(hash.Sum(nil)),
		Database:    backupDatabase,
		CreatedAt:   time.Now().UTC().Format(time.RFC3339),
		StoragePath: filepath.ToSlash(filepath.Join(customerDatabaseBackupDir, rec.Name, finalName)),
	}
	manifest, err := json.MarshalIndent(artifact, "", "  ")
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not create the backup manifest."})
		return
	}
	manifestTmp, err := os.CreateTemp(dir, "."+id+".manifest.partial")
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not create the backup manifest."})
		return
	}
	manifestTmpPath := manifestTmp.Name()
	defer os.Remove(manifestTmpPath)
	if err := manifestTmp.Chmod(0600); err == nil {
		_, err = manifestTmp.Write(manifest)
	}
	if err == nil {
		err = manifestTmp.Sync()
	}
	closeErr := manifestTmp.Close()
	if err == nil {
		err = closeErr
	}
	if err == nil {
		err = os.Rename(manifestTmpPath, filepath.Join(dir, id+".json"))
	}
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not publish the backup manifest."})
		return
	}
	published = true
	c.JSON(http.StatusCreated, gin.H{"backup": artifact})
}

func customerDatabaseBackupsHandler(c *gin.Context) {
	c.Header("Cache-Control", "no-store")
	root, rec, ok := customerBackupTarget(c)
	if !ok {
		return
	}
	dir, err := customerBackupDirectory(root, rec.Name, false)
	if errors.Is(err, os.ErrNotExist) {
		c.JSON(http.StatusOK, gin.H{"backups": []customerDatabaseBackupArtifact{}})
		return
	}
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not read private backup storage."})
		return
	}
	entries, err := os.ReadDir(dir)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not list backups."})
		return
	}
	items := make([]customerDatabaseBackupArtifact, 0)
	for _, entry := range entries {
		if entry.IsDir() || entry.Type()&os.ModeSymlink != 0 || !strings.HasSuffix(entry.Name(), ".json") {
			continue
		}
		data, readErr := os.ReadFile(filepath.Join(dir, entry.Name()))
		if readErr != nil {
			continue
		}
		var item customerDatabaseBackupArtifact
		if json.Unmarshal(data, &item) != nil || item.Name != rec.Name || item.ID+".json" != entry.Name() || !customerDatabaseBackupIDPattern.MatchString(item.ID) {
			continue
		}
		items = append(items, item)
	}
	sort.Slice(items, func(i, j int) bool { return items[i].CreatedAt > items[j].CreatedAt })
	c.JSON(http.StatusOK, gin.H{"backups": items})
}

func customerDatabaseBackupDownloadHandler(c *gin.Context) {
	c.Header("Cache-Control", "no-store")
	root, rec, ok := customerBackupTarget(c)
	if !ok {
		return
	}
	id := c.Param("id")
	if !customerDatabaseBackupIDPattern.MatchString(id) {
		c.JSON(http.StatusBadRequest, gin.H{"error": "Invalid backup identifier."})
		return
	}
	dir, err := customerBackupDirectory(root, rec.Name, false)
	if err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "Backup not found."})
		return
	}
	data, err := os.ReadFile(filepath.Join(dir, id+".json"))
	if err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "Backup not found."})
		return
	}
	var item customerDatabaseBackupArtifact
	if err := json.Unmarshal(data, &item); err != nil || item.ID != id || item.Name != rec.Name || item.File != id+mustBackupExtension(item.Engine) {
		c.JSON(http.StatusNotFound, gin.H{"error": "Backup manifest is invalid."})
		return
	}
	path := filepath.Join(dir, item.File)
	info, err := os.Lstat(path)
	if err != nil || !info.Mode().IsRegular() || info.Mode()&os.ModeSymlink != 0 {
		c.JSON(http.StatusNotFound, gin.H{"error": "Backup file not found."})
		return
	}
	c.Header("Content-Type", "application/octet-stream")
	c.Header("Content-Disposition", mime.FormatMediaType("attachment", map[string]string{"filename": item.File}))
	c.File(path)
}

func mustBackupExtension(engine string) string {
	ext, _ := customerBackupExtension(engine)
	return ext
}
