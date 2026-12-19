package ai

import (
	"errors"
	"net/http"
	"net/url"
	"path/filepath"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
)

func TestLearnPromptSectionAskAndCheck(t *testing.T) {
	root := curriculumFixture(t)
	t.Setenv("DBPLAT_LEARNING_DIR", filepath.Dir(root))

	if s, err := learnPromptSection(nil); err != nil || s != "" {
		t.Fatalf("nil context = %q, %v", s, err)
	}

	ask, err := learnPromptSection(&LearnContext{Lesson: "operating-systems/macos/01-first", Environment: "linux"})
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{"LEARN TUTOR MODE", "First lesson", "examples for Linux", "OFFICIAL DOCUMENTATION POLICY", "Never invent a URL", "Apple: Terminal User Guide <https://support.apple.com/guide/terminal/welcome/mac>", "Body text."} {
		if !strings.Contains(ask, want) {
			t.Errorf("ask section lacks %q", want)
		}
	}
	if strings.Contains(ask, "SECRET-MARKING-NOTE") || strings.Contains(ask, "EXERCISE CHECK") {
		t.Error("ask mode must not include marking notes")
	}

	check, err := learnPromptSection(&LearnContext{Lesson: "operating-systems/macos/01-first", Mode: "check", Exercise: "E1"})
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{"EXERCISE CHECK", "Exercise E1: Try it (kind: read-only)", "SECRET-MARKING-NOTE", "Result: partly correct", "examples for macOS"} {
		if !strings.Contains(check, want) {
			t.Errorf("check section lacks %q", want)
		}
	}

	for name, lc := range map[string]LearnContext{
		"unknown lesson":     {Lesson: "operating-systems/macos/09-nope"},
		"traversal":          {Lesson: "../../../etc/passwd"},
		"bad environment":    {Lesson: "operating-systems/macos/01-first", Environment: "windows"},
		"bad mode":           {Lesson: "operating-systems/macos/01-first", Mode: "grade"},
		"unknown exercise":   {Lesson: "operating-systems/macos/01-first", Mode: "check", Exercise: "E9"},
		"check, no exercise": {Lesson: "operating-systems/macos/01-first", Mode: "check"},
	} {
		lc := lc
		if _, err := learnPromptSection(&lc); !errors.Is(err, errLearnContext) {
			t.Errorf("%s: err = %v, want errLearnContext", name, err)
		}
	}
}

// A bad learn context is refused before any model client is created.
func TestChatRejectsBadLearnContextBeforeCallingModel(t *testing.T) {
	root := curriculumFixture(t)
	t.Setenv("DBPLAT_LEARNING_DIR", filepath.Dir(root))
	gin.SetMode(gin.TestMode)
	called := false
	a := &Agent{newClient: func() (*Client, error) { called = true; return nil, ErrMissingAPIKey }, maxIterations: 1}
	r := gin.New()
	r.POST("/api/v1/ai/chat", a.handleChat)

	w := doJSON(r, http.MethodPost, "/api/v1/ai/chat", `{"message":"hi","learn":{"lesson":"operating-systems/macos/09-nope"}}`)
	if w.Code != http.StatusBadRequest || called {
		t.Fatalf("bad lesson = %d (client called: %v), want 400 without a model call", w.Code, called)
	}
	// A valid learn context reaches the normal path (here: no API key -> 503).
	w = doJSON(r, http.MethodPost, "/api/v1/ai/chat", `{"message":"hi","learn":{"lesson":"operating-systems/macos/01-first","environment":"compare"}}`)
	if w.Code != http.StatusServiceUnavailable || !called {
		t.Fatalf("valid lesson = %d (client called: %v), want 503 from the missing key", w.Code, called)
	}
}

// Every official source in the curriculum can be reached by the tutor's web
// search, so it can confirm the specific page it cites.
func TestCurriculumSourcesAreSearchable(t *testing.T) {
	root := repoCurriculum(t)
	areas, err := loadCurriculum(root)
	if err != nil {
		t.Fatal(err)
	}
	covered := func(raw string) bool {
		u, err := url.Parse(raw)
		if err != nil {
			return false
		}
		host := strings.ToLower(u.Hostname())
		for _, d := range defaultWebDomains {
			if host == d || strings.HasSuffix(host, "."+d) {
				return true
			}
		}
		return false
	}
	for _, a := range areas {
		for _, s := range a.Subjects {
			if !covered(s.Official.URL) {
				t.Errorf("%s/%s official %s is not in defaultWebDomains", a.ID, s.ID, s.Official.URL)
			}
			for _, sum := range s.Lessons {
				l, err := loadLesson(root, sum.ID)
				if err != nil {
					t.Errorf("%s: %v", sum.ID, err)
					continue
				}
				for _, r := range append(append([]OfficialRef{}, l.References...), l.Supplementary...) {
					if !covered(r.URL) {
						t.Errorf("%s reference %s is not in defaultWebDomains", sum.ID, r.URL)
					}
				}
			}
		}
	}
}

// Every real lesson builds a tutor prompt, and each exercise can be checked.
func TestRepositoryLessonsBuildTutorPrompts(t *testing.T) {
	root := repoCurriculum(t)
	t.Setenv("DBPLAT_LEARNING_DIR", filepath.Dir(root))
	areas, err := loadCurriculum(root)
	if err != nil {
		t.Fatal(err)
	}
	for _, a := range areas {
		for _, s := range a.Subjects {
			for _, sum := range s.Lessons {
				l, err := loadLesson(root, sum.ID)
				if err != nil {
					t.Errorf("%s: %v", sum.ID, err)
					continue
				}
				for _, env := range []string{"macos", "linux", "compare"} {
					if _, err := learnPromptSection(&LearnContext{Lesson: sum.ID, Environment: env}); err != nil {
						t.Errorf("%s (%s): %v", sum.ID, env, err)
					}
				}
				for _, ex := range l.Exercises {
					if _, err := learnPromptSection(&LearnContext{Lesson: sum.ID, Mode: "check", Exercise: ex.ID}); err != nil {
						t.Errorf("%s %s: %v", sum.ID, ex.ID, err)
					}
				}
			}
		}
	}
}
