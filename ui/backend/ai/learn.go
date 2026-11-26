package ai

// learn.go -- the read-only Learn library behind the UI's LEARN tab.
//
//   GET /api/v1/learn/index          documents grouped for browsing
//   GET /api/v1/learn/doc?file=...   one Markdown document
//   GET /api/v1/learn/search?q=...   ranked search, same scoring as Ask AI
//
// Structured lessons (curriculum, lesson, progress) are in
// learn_curriculum.go; the tutor mode Ask AI uses for them is teaching.go.
//
// Learn shows exactly what Ask AI knows: the same docs/ and patch_scripts/
// roots (docsRoot, scriptsRoot) and the same section search (searchDocs,
// searchScripts, searchApprovedTools). Everything is read-only, Markdown
// only, confined to those two roots, size-capped and passed through
// scrubString so secret-looking values are masked.

import (
	"errors"
	"io"
	"io/fs"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
)

const (
	maxLearnResults   = 20
	minLearnDocBytes  = 200 // smaller files are empty placeholders
	learnTemplateMark = "Describe when this procedure"
)

// learnPrefixes are the only top-level folders Learn will read from.
var learnPrefixes = []string{"docs", "patch_scripts"}

// learnGroupLabels names the browse groups; other docs/ folders use their own
// name, capitalised.
var learnGroupLabels = map[string]string{
	"troubleshooting":                        "Troubleshooting fixes",
	"patch_scripts":                          "Incident guides",
	"reference":                              "Reference",
	"runbooks":                               "Runbooks",
	"deployment-guides":                      "Deployment guides",
	"history":                                "History",
	"architecture":                           "Architecture",
	"Database_Assessment_Platform_Docs_Pack": "Docs pack",
	"Database_Assessment_Platform_V1_Showcase": "V1 showcase",
	"demos": "Demos",
}

// learnGroupOrder puts the most useful groups first; others follow A-Z.
var learnGroupOrder = []string{"Troubleshooting fixes", "Incident guides", "Reference", "Runbooks", "Deployment guides", "History", "Architecture", "Docs pack", "V1 showcase", "Demos"}

func learnGroupRank(group string) int {
	for i, g := range learnGroupOrder {
		if g == group {
			return i
		}
	}
	if group == "General" {
		return len(learnGroupOrder) + 1
	}
	return len(learnGroupOrder)
}

type learnEntry struct {
	File     string `json:"file"`
	Title    string `json:"title"`
	Group    string `json:"group"`
	Bytes    int64  `json:"bytes"`
	Modified string `json:"modified"`
}

type learnDoc struct {
	File      string `json:"file"`
	Title     string `json:"title"`
	Group     string `json:"group"`
	Modified  string `json:"modified"`
	Text      string `json:"text"`
	Truncated bool   `json:"truncated"`
}

type learnHit struct {
	knowledgeResult
	Openable bool `json:"openable"`
}

// learnRoots maps each allowed prefix to its folder on disk.
func learnRoots() map[string]string {
	docs := docsRoot()
	if docs == "" {
		return map[string]string{}
	}
	return map[string]string{"docs": docs, "patch_scripts": scriptsRoot(docs)}
}

func learnGroup(rel string) string {
	parts := strings.Split(rel, "/")
	key := parts[0]
	if key == "docs" {
		if len(parts) <= 2 {
			return "General"
		}
		key = parts[1]
	}
	if label, ok := learnGroupLabels[key]; ok {
		return label
	}
	name := strings.ReplaceAll(strings.ReplaceAll(key, "_", " "), "-", " ")
	if name == "" {
		return "General"
	}
	return strings.ToUpper(name[:1]) + name[1:]
}

func learnTitle(text, rel string) string {
	for _, line := range strings.Split(text, "\n") {
		t := strings.TrimSpace(line)
		if strings.HasPrefix(t, "# ") {
			return strings.TrimSpace(strings.TrimPrefix(t, "# "))
		}
	}
	name := strings.TrimSuffix(filepath.Base(rel), filepath.Ext(rel))
	return strings.ReplaceAll(strings.ReplaceAll(name, "_", " "), "-", " ")
}

// learnIndex lists the readable Markdown documents and counts the ones it
// hides (empty files and unfilled templates), so the UI can say so.
func learnIndex(roots map[string]string) ([]learnEntry, int) {
	var out []learnEntry
	hidden := 0
	for _, prefix := range learnPrefixes {
		root, ok := roots[prefix]
		if !ok || !isDirectory(root) {
			continue
		}
		_ = filepath.WalkDir(root, func(p string, d fs.DirEntry, err error) error {
			if err != nil {
				return nil
			}
			if d.IsDir() {
				if p != root && strings.HasPrefix(d.Name(), ".") {
					return filepath.SkipDir
				}
				return nil
			}
			if d.Type()&fs.ModeSymlink != 0 || !strings.HasSuffix(strings.ToLower(d.Name()), ".md") {
				return nil
			}
			info, err := d.Info()
			if err != nil || info.Size() > maxDocFileBytes {
				return nil
			}
			data, err := os.ReadFile(p)
			if err != nil {
				return nil
			}
			text := string(data)
			if info.Size() < minLearnDocBytes || strings.Contains(text, learnTemplateMark) {
				hidden++
				return nil
			}
			sub, err := filepath.Rel(root, p)
			if err != nil {
				return nil
			}
			rel := filepath.ToSlash(filepath.Join(prefix, sub))
			out = append(out, learnEntry{File: rel, Title: learnTitle(text, rel), Group: learnGroup(rel), Bytes: info.Size(), Modified: info.ModTime().UTC().Format(time.RFC3339)})
			return nil
		})
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].Group != out[j].Group {
			ri, rj := learnGroupRank(out[i].Group), learnGroupRank(out[j].Group)
			if ri != rj {
				return ri < rj
			}
			return out[i].Group < out[j].Group
		}
		return strings.ToLower(out[i].Title) < strings.ToLower(out[j].Title)
	})
	return out, hidden
}

var errLearnNotAllowed = errors.New("not an allowed Learn document")

// learnResolve turns "docs/x/y.md" into a real path inside an allowed root,
// refusing absolute paths, "..", other folders, non-Markdown files and
// symlinks (including a symlinked root escape).
func learnResolve(roots map[string]string, rel string) (string, string, error) {
	rel = filepath.ToSlash(strings.TrimSpace(rel))
	if rel == "" || strings.HasPrefix(rel, "/") || strings.Contains(rel, "\\") || !strings.HasSuffix(strings.ToLower(rel), ".md") {
		return "", "", errLearnNotAllowed
	}
	for _, part := range strings.Split(rel, "/") {
		if part == ".." || part == "." || part == "" {
			return "", "", errLearnNotAllowed
		}
	}
	prefix, sub, ok := strings.Cut(rel, "/")
	root, known := roots[prefix]
	if !ok || !known || root == "" {
		return "", "", errLearnNotAllowed
	}
	full := filepath.Join(root, filepath.FromSlash(sub))
	info, err := os.Lstat(full)
	if err != nil || !info.Mode().IsRegular() {
		return "", "", errLearnNotAllowed
	}
	realRoot, err1 := filepath.EvalSymlinks(root)
	realFull, err2 := filepath.EvalSymlinks(full)
	if err1 != nil || err2 != nil {
		return "", "", errLearnNotAllowed
	}
	if inside, err := filepath.Rel(realRoot, realFull); err != nil || inside == ".." || strings.HasPrefix(inside, ".."+string(filepath.Separator)) {
		return "", "", errLearnNotAllowed
	}
	return full, rel, nil
}

func learnReadDoc(roots map[string]string, rel string) (learnDoc, error) {
	full, clean, err := learnResolve(roots, rel)
	if err != nil {
		return learnDoc{}, err
	}
	info, err := os.Stat(full)
	if err != nil {
		return learnDoc{}, errLearnNotAllowed
	}
	f, err := os.Open(full)
	if err != nil {
		return learnDoc{}, errLearnNotAllowed
	}
	defer f.Close()
	data, err := io.ReadAll(io.LimitReader(f, maxDocFileBytes+1))
	if err != nil {
		return learnDoc{}, errLearnNotAllowed
	}
	truncated := len(data) > maxDocFileBytes
	if truncated {
		data = data[:maxDocFileBytes]
	}
	text := string(data)
	return learnDoc{File: clean, Title: learnTitle(text, clean), Group: learnGroup(clean), Modified: info.ModTime().UTC().Format(time.RFC3339), Text: scrubString(text), Truncated: truncated}, nil
}

// learnSearch ranks sections exactly as Ask AI's search_runbooks does, but
// returns more results, and marks which ones the reading pane can open.
func learnSearch(roots map[string]string, query string) []learnHit {
	docs, ok := roots["docs"]
	if !ok || docs == "" {
		return nil
	}
	if len([]rune(query)) > maxQueryChars {
		query = string([]rune(query)[:maxQueryChars])
	}
	found, _ := searchDocs(docs, query)
	scripts, _ := searchScripts(roots["patch_scripts"], query)
	tools, _ := searchApprovedTools(toolsRoot(docs), query)
	all := append(append(found, scripts...), tools...)
	sort.SliceStable(all, func(i, j int) bool { return all[i].Score > all[j].Score })
	if len(all) > maxLearnResults {
		all = all[:maxLearnResults]
	}
	out := make([]learnHit, 0, len(all))
	for _, r := range all {
		_, _, err := learnResolve(roots, r.File)
		out = append(out, learnHit{knowledgeResult: r, Openable: err == nil})
	}
	return out
}

func registerLearnRoutes(r *gin.Engine) {
	// Structured lessons and progress (learn_curriculum.go).
	registerCurriculumRoutes(r, &progressStore{path: learnProgressPath()})

	r.GET("/api/v1/learn/index", func(c *gin.Context) {
		entries, hidden := learnIndex(learnRoots())
		c.JSON(http.StatusOK, gin.H{"documents": entries, "hidden": hidden})
	})
	r.GET("/api/v1/learn/doc", func(c *gin.Context) {
		doc, err := learnReadDoc(learnRoots(), c.Query("file"))
		if err != nil {
			c.JSON(http.StatusNotFound, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusOK, doc)
	})
	r.GET("/api/v1/learn/search", func(c *gin.Context) {
		q := strings.TrimSpace(c.Query("q"))
		c.JSON(http.StatusOK, gin.H{"query": q, "results": learnSearch(learnRoots(), q)})
	})
}
