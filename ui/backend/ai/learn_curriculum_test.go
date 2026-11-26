package ai

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
)

// repoCurriculum is the real learning/curriculum folder of this repository.
func repoCurriculum(t *testing.T) string {
	t.Helper()
	root := filepath.Clean(filepath.Join("..", "..", "..", "learning", "curriculum"))
	if !isDirectory(root) {
		t.Fatalf("no curriculum folder at %s", root)
	}
	return root
}

// curriculumFixture writes a small curriculum with one lesson.
func curriculumFixture(t *testing.T) string {
	t.Helper()
	root := filepath.Join(t.TempDir(), "curriculum")
	writeDoc(t, root, "curriculum.yaml", `version: 1
areas:
  - id: operating-systems
    title: Operating systems
    summary: s
    subjects:
      - id: macos
        title: macOS
        summary: s
        official: {title: Terminal User Guide, owner: Apple, url: "https://support.apple.com/guide/terminal/welcome/mac"}
      - id: zsh
        title: zsh
        summary: s
        official: {title: Zsh manual, owner: Zsh project, url: "https://zsh.sourceforge.io/Doc/Release/Files.html"}
`)
	writeDoc(t, root, "operating-systems/macos/01-first.md", `---
title: First lesson
level: beginner
minutes: 10
summary: one
objectives: [Do a thing]
environments: [macos, linux]
references:
  - {title: Terminal User Guide, owner: Apple, url: "https://support.apple.com/guide/terminal/welcome/mac"}
---
# First lesson

Body text.

::: macos
mac only
:::

## Quiz

### Which is right?
- [ ] no
- [x] yes
Explanation: because.

## Exercises

### E1. Try it
Kind: read-only
Run a thing.
Good answer: SECRET-MARKING-NOTE the right thing.
`)
	writeDoc(t, root, "operating-systems/macos/02-second.md", `---
title: Second lesson
level: intermediate
minutes: 20
summary: two
objectives: [Do another thing]
references:
  - {title: Terminal User Guide, owner: Apple, url: "https://support.apple.com/guide/terminal/welcome/mac"}
---
# Second
Text.
`)
	return root
}

func TestCurriculumFixtureLoads(t *testing.T) {
	root := curriculumFixture(t)
	areas, err := loadCurriculum(root)
	if err != nil {
		t.Fatal(err)
	}
	subjects := areas[0].Subjects
	if subjects[0].Status != "available" || len(subjects[0].Lessons) != 2 {
		t.Fatalf("macos = %+v, want available with 2 lessons", subjects[0])
	}
	if subjects[1].Status != "planned" || len(subjects[1].Lessons) != 0 {
		t.Fatalf("zsh = %+v, want planned with no lessons", subjects[1])
	}
	l, err := loadLesson(root, "operating-systems/macos/01-first")
	if err != nil {
		t.Fatal(err)
	}
	if len(l.Quiz) != 1 || l.Quiz[0].Answer != 1 || l.Quiz[0].Explanation != "because." {
		t.Fatalf("quiz = %+v", l.Quiz)
	}
	if len(l.Exercises) != 1 || l.Exercises[0].ID != "E1" || l.Exercises[0].Kind != "read-only" || !strings.Contains(l.Exercises[0].Rubric, "SECRET-MARKING-NOTE") {
		t.Fatalf("exercises = %+v", l.Exercises)
	}
	if strings.Contains(l.Body, "## Quiz") || strings.Contains(l.Body, "Good answer") {
		t.Fatalf("body must not contain the quiz or marking notes:\n%s", l.Body)
	}
	if l.Next != "operating-systems/macos/02-second" || l.Previous != "" {
		t.Fatalf("next/previous = %q/%q", l.Next, l.Previous)
	}
}

func TestLessonPathRefusesEscapes(t *testing.T) {
	root := curriculumFixture(t)
	outside := filepath.Join(filepath.Dir(root), "outside.md")
	if err := os.WriteFile(outside, []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(root, "operating-systems", "macos", "03-link.md")
	if err := os.Symlink(outside, link); err != nil {
		t.Skip("symlinks not supported")
	}
	for _, id := range []string{"../outside", "operating-systems/macos/../../x", "/etc/passwd", "operating-systems/macos/03-link", "operating-systems/macos/first", "", "a/b/c/d"} {
		if _, err := lessonPath(root, id); err == nil {
			t.Errorf("lessonPath(%q) accepted", id)
		}
	}
	if _, err := lessonPath(root, "operating-systems/macos/01-first"); err != nil {
		t.Errorf("valid lesson refused: %v", err)
	}
}

func TestLessonParserRejectsBadContent(t *testing.T) {
	cases := map[string]string{
		"no answer":       "### Q?\n- [ ] a\n- [ ] b\nExplanation: x\n",
		"two answers":     "### Q?\n- [x] a\n- [x] b\nExplanation: x\n",
		"no explanation":  "### Q?\n- [ ] a\n- [x] b\n",
		"one option only": "### Q?\n- [x] a\nExplanation: x\n",
	}
	for name, quiz := range cases {
		if _, err := parseQuiz(quiz); err == nil {
			t.Errorf("%s: quiz accepted", name)
		}
	}
	if _, err := parseExercises("### E1. x\nKind: risky\nDo it.\nGood answer: y\n"); err == nil {
		t.Error("unknown exercise kind accepted")
	}
	if _, err := parseExercises("### E1. x\nKind: read-only\nDo it.\n"); err == nil {
		t.Error("exercise without marking notes accepted")
	}
	bad := lessonHeader{Title: "t", Level: "expert", Minutes: 5, Objectives: []string{"o"}, References: []OfficialRef{{Title: "t", Owner: "o", URL: "https://x.example/"}}}
	if validateHeader(bad) == nil {
		t.Error("unknown level accepted")
	}
	bad.Level, bad.References[0].URL = "beginner", "http://x.example/"
	if validateHeader(bad) == nil {
		t.Error("non-https reference accepted")
	}
}

var envBlockLine = regexp.MustCompile(`^:::\s*(macos|linux)?\s*$`)

// TestRepositoryCurriculumIsComplete checks every real lesson in the repo.
func TestRepositoryCurriculumIsComplete(t *testing.T) {
	root := repoCurriculum(t)
	areas, err := loadCurriculum(root)
	if err != nil {
		t.Fatal(err)
	}
	want := []string{"operating-systems", "programming", "containers", "cloud-engineering", "databases", "observability", "runshore"}
	if len(areas) != len(want) {
		t.Fatalf("areas = %d, want %d", len(areas), len(want))
	}
	lessons := 0
	for i, a := range areas {
		if a.ID != want[i] {
			t.Errorf("area %d = %q, want %q", i, a.ID, want[i])
		}
		for _, s := range a.Subjects {
			for _, sum := range s.Lessons {
				lessons++
				l, err := loadLesson(root, sum.ID)
				if err != nil {
					t.Errorf("%s: %v", sum.ID, err)
					continue
				}
				if len(l.Quiz) < 2 || len(l.Exercises) < 1 {
					t.Errorf("%s: wants at least 2 quiz questions and 1 exercise", sum.ID)
				}
				if strings.Contains(l.Body, "Good answer:") {
					t.Errorf("%s: marking notes leaked into the body", sum.ID)
				}
				checkEnvBlocks(t, sum.ID, l.Body, l.Environments)
			}
		}
	}
	// Every .md under the curriculum must be a listed, valid lesson.
	files := 0
	_ = filepath.WalkDir(root, func(p string, d os.DirEntry, err error) error {
		if err == nil && !d.IsDir() && strings.HasSuffix(p, ".md") {
			files++
		}
		return nil
	})
	if files != lessons || lessons == 0 {
		t.Fatalf("%d lesson files but %d valid lessons listed", files, lessons)
	}
}

func checkEnvBlocks(t *testing.T, id, body string, envs []string) {
	t.Helper()
	open, inFence, used := "", false, map[string]bool{}
	for n, line := range strings.Split(body, "\n") {
		trimmed := strings.TrimSpace(line)
		if strings.HasPrefix(trimmed, "```") {
			inFence = !inFence
		}
		if inFence || !strings.HasPrefix(trimmed, ":::") {
			continue
		}
		m := envBlockLine.FindStringSubmatch(trimmed)
		switch {
		case m == nil:
			t.Errorf("%s line %d: bad block marker %q", id, n+1, trimmed)
		case m[1] != "" && open != "":
			t.Errorf("%s line %d: nested block", id, n+1)
		case m[1] != "":
			open = m[1]
			used[open] = true
		case open == "":
			t.Errorf("%s line %d: ::: closes nothing", id, n+1)
		default:
			open = ""
		}
	}
	if open != "" {
		t.Errorf("%s: unclosed ::: %s block", id, open)
	}
	for env := range used {
		if !containsString(envs, env) {
			t.Errorf("%s uses ::: %s but its header environments are %v", id, env, envs)
		}
	}
}

func curriculumEngine(t *testing.T, root string) (*gin.Engine, *progressStore) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	t.Setenv("DBPLAT_LEARNING_DIR", filepath.Dir(root))
	store := &progressStore{path: filepath.Join(t.TempDir(), "p", "learn-progress.json")}
	r := gin.New()
	registerCurriculumRoutes(r, store)
	return r, store
}

func doJSON(r *gin.Engine, method, path, body string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func TestCurriculumRoutesNeverSendMarkingNotes(t *testing.T) {
	r, _ := curriculumEngine(t, curriculumFixture(t))
	w := doJSON(r, http.MethodGet, "/api/v1/learn/curriculum", "")
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"status":"planned"`) {
		t.Fatalf("curriculum = %d %s", w.Code, w.Body.String())
	}
	w = doJSON(r, http.MethodGet, "/api/v1/learn/lesson?id=operating-systems/macos/01-first", "")
	if w.Code != http.StatusOK {
		t.Fatalf("lesson = %d %s", w.Code, w.Body.String())
	}
	if strings.Contains(w.Body.String(), "SECRET-MARKING-NOTE") || strings.Contains(w.Body.String(), "rubric") {
		t.Fatalf("marking notes sent to the browser: %s", w.Body.String())
	}
	if w = doJSON(r, http.MethodGet, "/api/v1/learn/lesson?id=../../etc/passwd", ""); w.Code != http.StatusNotFound {
		t.Fatalf("traversal = %d, want 404", w.Code)
	}
}

func TestProgressStoreSavesPrivatelyAndValidates(t *testing.T) {
	root := curriculumFixture(t)
	r, store := curriculumEngine(t, root)

	w := doJSON(r, http.MethodGet, "/api/v1/learn/progress", "")
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"environment":"macos"`) {
		t.Fatalf("empty progress = %d %s", w.Code, w.Body.String())
	}
	w = doJSON(r, http.MethodPut, "/api/v1/learn/progress", `{"environment":"linux","lesson":"operating-systems/macos/01-first","status":"completed","quiz_score":1,"quiz_total":1}`)
	if w.Code != http.StatusOK {
		t.Fatalf("update = %d %s", w.Code, w.Body.String())
	}
	var p LearnProgress
	if err := json.Unmarshal(w.Body.Bytes(), &p); err != nil {
		t.Fatal(err)
	}
	entry := p.Lessons["operating-systems/macos/01-first"]
	if p.Environment != "linux" || entry.Status != "completed" || entry.QuizScore == nil || *entry.QuizScore != 1 {
		t.Fatalf("progress = %+v", p)
	}
	info, err := os.Stat(store.path)
	if err != nil || info.Mode().Perm() != 0o600 {
		t.Fatalf("progress file mode = %v, %v; want 0600", info.Mode().Perm(), err)
	}
	if dir, _ := os.Stat(filepath.Dir(store.path)); dir.Mode().Perm() != 0o700 {
		t.Fatalf("progress folder mode = %v, want 0700", dir.Mode().Perm())
	}

	for name, body := range map[string]string{
		"unknown lesson":   `{"lesson":"operating-systems/macos/09-nope","status":"completed"}`,
		"bad status":       `{"lesson":"operating-systems/macos/01-first","status":"done"}`,
		"bad environment":  `{"environment":"windows"}`,
		"score over total": `{"lesson":"operating-systems/macos/01-first","status":"completed","quiz_score":3,"quiz_total":2}`,
		"unknown field":    `{"lesson":"operating-systems/macos/01-first","status":"completed","admin":true}`,
		"nothing to do":    `{}`,
	} {
		if w := doJSON(r, http.MethodPut, "/api/v1/learn/progress", body); w.Code == http.StatusOK {
			t.Errorf("%s accepted: %s", name, w.Body.String())
		}
	}

	if _, err := store.apply(root, progressUpdate{Lesson: "operating-systems/macos/01-first", Status: "reset"}, time.Now()); err != nil {
		t.Fatal(err)
	}
	if p, _ := store.load(); len(p.Lessons) != 0 || p.Environment != "linux" {
		t.Fatalf("after reset = %+v", p)
	}
}
