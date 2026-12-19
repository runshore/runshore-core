package ai

// learn_curriculum.go -- structured lessons and learner progress for the
// LEARN tab (2026-11-12).
//
//   GET /api/v1/learn/curriculum      areas -> subjects -> lessons
//   GET /api/v1/learn/lesson?id=...   one lesson: header, body, quiz, exercises
//   GET /api/v1/learn/progress        the learner's progress
//   PUT /api/v1/learn/progress        update one lesson, or the environment
//
// Lessons are Markdown files with a YAML header:
//   learning/curriculum/<area>/<subject>/NN-slug.md
// and the areas and subjects (with each subject's official documentation)
// are listed in learning/curriculum/curriculum.yaml. A subject with no lesson
// files yet is reported as "planned". Everything here is read-only and
// confined to the curriculum folder; lesson text passes through scrubString.
//
// Exercise marking notes ("Good answer:") are never sent to the browser: the
// tutor reads them server-side (teaching.go) when it checks an answer.
//
// Progress is one JSON file outside the repository: LEARN_PROGRESS_FILE, else
// ~/.dbplat/learn-progress.json (directory 0700, file 0600), like saved chats.

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
	"gopkg.in/yaml.v3"
)

const (
	maxLessonBytes     = 256 << 10
	maxCurriculumBytes = 64 << 10
	maxProgressBytes   = 256 << 10
	maxProgressBody    = 8 << 10
)

var (
	lessonIDPattern  = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{0,39}/[a-z0-9][a-z0-9-]{0,39}/[0-9]{2}-[a-z0-9][a-z0-9-]{0,59}$`)
	segmentPattern   = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{0,39}$`)
	exerciseHeading  = regexp.MustCompile(`^(E[0-9]{1,2})\.\s+(.+)$`)
	lessonLevels     = []string{"beginner", "intermediate", "advanced"}
	learnEnvs        = []string{"macos", "linux", "compare"}
	exerciseKinds    = []string{"read-only", "configuration", "state-changing", "destructive"}
	progressStatuses = []string{"started", "completed", "review"}
	errNoCurriculum  = errors.New("no curriculum folder (learning/curriculum)")
	errLessonUnknown = errors.New("unknown lesson")
)

// learningRoot is DBPLAT_LEARNING_DIR, else the "learning" folder beside docs/
// (in the repository or in an installed knowledge bundle).
func learningRoot() string {
	if d := strings.TrimSpace(os.Getenv("DBPLAT_LEARNING_DIR")); d != "" {
		return d
	}
	docs := docsRoot()
	if docs == "" {
		return ""
	}
	return filepath.Join(filepath.Dir(docs), "learning")
}

func curriculumRoot() string {
	root := learningRoot()
	if root == "" {
		return ""
	}
	return filepath.Join(root, "curriculum")
}

// ---- types -------------------------------------------------------------

// OfficialRef is one documentation source: who publishes it and where.
type OfficialRef struct {
	Title string `yaml:"title" json:"title"`
	Owner string `yaml:"owner" json:"owner"`
	URL   string `yaml:"url" json:"url"`
	Note  string `yaml:"note,omitempty" json:"note,omitempty"`
}

type curriculumFile struct {
	Version int              `yaml:"version"`
	Areas   []CurriculumArea `yaml:"areas"`
}

// CurriculumArea is one of the major learning areas.
type CurriculumArea struct {
	ID       string              `yaml:"id" json:"id"`
	Title    string              `yaml:"title" json:"title"`
	Summary  string              `yaml:"summary" json:"summary"`
	Subjects []CurriculumSubject `yaml:"subjects" json:"subjects"`
}

// CurriculumSubject is one technology inside an area.
type CurriculumSubject struct {
	ID       string          `yaml:"id" json:"id"`
	Title    string          `yaml:"title" json:"title"`
	Summary  string          `yaml:"summary" json:"summary"`
	Official OfficialRef     `yaml:"official" json:"official"`
	Status   string          `yaml:"-" json:"status"` // available | planned
	Lessons  []LessonSummary `yaml:"-" json:"lessons"`
}

// LessonSummary is one row of a subject's lesson list.
type LessonSummary struct {
	ID      string `json:"id"`
	Title   string `json:"title"`
	Level   string `json:"level"`
	Minutes int    `json:"minutes"`
	Summary string `json:"summary"`
}

type lessonHeader struct {
	Title         string        `yaml:"title"`
	Level         string        `yaml:"level"`
	Minutes       int           `yaml:"minutes"`
	Summary       string        `yaml:"summary"`
	Objectives    []string      `yaml:"objectives"`
	Prerequisites []string      `yaml:"prerequisites"`
	Environments  []string      `yaml:"environments"`
	References    []OfficialRef `yaml:"references"`
	Supplementary []OfficialRef `yaml:"supplementary"`
}

// QuizQuestion is a multiple-choice check with exactly one right answer.
type QuizQuestion struct {
	ID          string   `json:"id"`
	Question    string   `json:"question"`
	Options     []string `json:"options"`
	Answer      int      `json:"answer"`
	Explanation string   `json:"explanation"`
}

// LessonExercise is a practical task. Rubric stays on the server.
type LessonExercise struct {
	ID     string `json:"id"`
	Title  string `json:"title"`
	Kind   string `json:"kind"`
	Task   string `json:"task"`
	Rubric string `json:"-"`
}

// Lesson is everything the LEARN tab shows for one lesson.
type Lesson struct {
	ID            string           `json:"id"`
	Area          string           `json:"area"`
	AreaTitle     string           `json:"area_title"`
	Subject       string           `json:"subject"`
	SubjectTitle  string           `json:"subject_title"`
	Title         string           `json:"title"`
	Level         string           `json:"level"`
	Minutes       int              `json:"minutes"`
	Summary       string           `json:"summary"`
	Objectives    []string         `json:"objectives"`
	Prerequisites []string         `json:"prerequisites"`
	Environments  []string         `json:"environments"`
	References    []OfficialRef    `json:"references"`
	Supplementary []OfficialRef    `json:"supplementary"`
	Body          string           `json:"body"`
	Quiz          []QuizQuestion   `json:"quiz"`
	Exercises     []LessonExercise `json:"exercises"`
	Previous      string           `json:"previous,omitempty"`
	Next          string           `json:"next,omitempty"`
}

// ---- curriculum ----------------------------------------------------------

// validOfficialRef requires a title, an owner and an https URL with a host.
func validOfficialRef(r OfficialRef) error {
	if strings.TrimSpace(r.Title) == "" || strings.TrimSpace(r.Owner) == "" {
		return errors.New("reference needs a title and an owner")
	}
	u, err := url.Parse(strings.TrimSpace(r.URL))
	if err != nil || u.Scheme != "https" || u.Host == "" {
		return fmt.Errorf("reference %q needs an https URL", r.Title)
	}
	return nil
}

func readCapped(path string, limit int64) ([]byte, error) {
	info, err := os.Lstat(path)
	if err != nil || !info.Mode().IsRegular() {
		return nil, errLessonUnknown
	}
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	data, err := io.ReadAll(io.LimitReader(f, limit+1))
	if err != nil {
		return nil, err
	}
	if int64(len(data)) > limit {
		return nil, fmt.Errorf("%s is larger than %d bytes", filepath.Base(path), limit)
	}
	return data, nil
}

func decodeStrict(data []byte, out any) error {
	dec := yaml.NewDecoder(bytes.NewReader(data))
	dec.KnownFields(true)
	return dec.Decode(out)
}

// loadCurriculum reads curriculum.yaml and lists each subject's lessons.
func loadCurriculum(root string) ([]CurriculumArea, error) {
	if root == "" || !isDirectory(root) {
		return nil, errNoCurriculum
	}
	data, err := readCapped(filepath.Join(root, "curriculum.yaml"), maxCurriculumBytes)
	if err != nil {
		return nil, fmt.Errorf("curriculum.yaml: %w", err)
	}
	var file curriculumFile
	if err := decodeStrict(data, &file); err != nil {
		return nil, fmt.Errorf("curriculum.yaml: %w", err)
	}
	seen := map[string]bool{}
	for ai := range file.Areas {
		area := &file.Areas[ai]
		if !segmentPattern.MatchString(area.ID) || seen[area.ID] || strings.TrimSpace(area.Title) == "" {
			return nil, fmt.Errorf("curriculum.yaml: bad or duplicate area %q", area.ID)
		}
		seen[area.ID] = true
		subjects := map[string]bool{}
		for si := range area.Subjects {
			s := &area.Subjects[si]
			if !segmentPattern.MatchString(s.ID) || subjects[s.ID] || strings.TrimSpace(s.Title) == "" {
				return nil, fmt.Errorf("curriculum.yaml: bad or duplicate subject %q in %s", s.ID, area.ID)
			}
			subjects[s.ID] = true
			if err := validOfficialRef(s.Official); err != nil {
				return nil, fmt.Errorf("curriculum.yaml: %s/%s official: %w", area.ID, s.ID, err)
			}
			s.Lessons = listLessons(root, area.ID, s.ID)
			s.Status = "planned"
			if len(s.Lessons) > 0 {
				s.Status = "available"
			}
		}
	}
	return file.Areas, nil
}

// listLessons returns the readable lessons of one subject, in file order.
// A lesson that fails to parse is left out here; the tests report it.
func listLessons(root, area, subject string) []LessonSummary {
	dir := filepath.Join(root, area, subject)
	entries, err := os.ReadDir(dir)
	if err != nil {
		return []LessonSummary{}
	}
	var out []LessonSummary
	for _, e := range entries {
		name := e.Name()
		if e.IsDir() || e.Type()&os.ModeSymlink != 0 || !strings.HasSuffix(name, ".md") {
			continue
		}
		id := area + "/" + subject + "/" + strings.TrimSuffix(name, ".md")
		if !lessonIDPattern.MatchString(id) {
			continue
		}
		h, _, err := readLessonFile(root, id)
		if err != nil {
			continue
		}
		out = append(out, LessonSummary{ID: id, Title: h.Title, Level: h.Level, Minutes: h.Minutes, Summary: h.Summary})
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].ID < out[j].ID })
	if out == nil {
		out = []LessonSummary{}
	}
	return out
}

// lessonPath resolves a lesson id to its file inside root, refusing anything
// that is not a regular file within the curriculum folder.
func lessonPath(root, id string) (string, error) {
	if root == "" || !lessonIDPattern.MatchString(id) {
		return "", errLessonUnknown
	}
	full := filepath.Join(root, filepath.FromSlash(id)+".md")
	info, err := os.Lstat(full)
	if err != nil || !info.Mode().IsRegular() {
		return "", errLessonUnknown
	}
	realRoot, err1 := filepath.EvalSymlinks(root)
	realFull, err2 := filepath.EvalSymlinks(full)
	if err1 != nil || err2 != nil {
		return "", errLessonUnknown
	}
	if inside, err := filepath.Rel(realRoot, realFull); err != nil || inside == ".." || strings.HasPrefix(inside, ".."+string(filepath.Separator)) {
		return "", errLessonUnknown
	}
	return full, nil
}

// readLessonFile parses the YAML header and returns it with the Markdown body.
func readLessonFile(root, id string) (lessonHeader, string, error) {
	path, err := lessonPath(root, id)
	if err != nil {
		return lessonHeader{}, "", err
	}
	data, err := readCapped(path, maxLessonBytes)
	if err != nil {
		return lessonHeader{}, "", err
	}
	text := strings.ReplaceAll(string(data), "\r\n", "\n")
	if !strings.HasPrefix(text, "---\n") {
		return lessonHeader{}, "", fmt.Errorf("%s: missing YAML header", id)
	}
	end := strings.Index(text[4:], "\n---\n")
	if end < 0 {
		return lessonHeader{}, "", fmt.Errorf("%s: unterminated YAML header", id)
	}
	var h lessonHeader
	if err := decodeStrict([]byte(text[4:4+end]), &h); err != nil {
		return lessonHeader{}, "", fmt.Errorf("%s: header: %w", id, err)
	}
	if err := validateHeader(h); err != nil {
		return lessonHeader{}, "", fmt.Errorf("%s: %w", id, err)
	}
	return h, text[4+end+5:], nil
}

func validateHeader(h lessonHeader) error {
	if strings.TrimSpace(h.Title) == "" {
		return errors.New("title is required")
	}
	if !containsString(lessonLevels, h.Level) {
		return fmt.Errorf("level must be one of %v", lessonLevels)
	}
	if h.Minutes < 1 || h.Minutes > 240 {
		return errors.New("minutes must be between 1 and 240")
	}
	if len(h.Objectives) == 0 {
		return errors.New("at least one objective is required")
	}
	for _, env := range h.Environments {
		if env != "macos" && env != "linux" {
			return fmt.Errorf("environment %q must be macos or linux", env)
		}
	}
	if len(h.References) == 0 {
		return errors.New("at least one official reference is required")
	}
	for _, r := range append(append([]OfficialRef{}, h.References...), h.Supplementary...) {
		if err := validOfficialRef(r); err != nil {
			return err
		}
	}
	return nil
}

// splitLessonSections returns the lesson body and its "## Quiz" and "## Exercises"
// sections (either may be absent).
func splitLessonSections(body string) (main, quiz, exercises string) {
	lines := strings.Split(body, "\n")
	var cur *[]string
	var m, q, e []string
	cur = &m
	inFence := false
	for _, line := range lines {
		t := strings.TrimSpace(line)
		if strings.HasPrefix(t, "```") {
			inFence = !inFence
		}
		if !inFence {
			switch t {
			case "## Quiz":
				cur = &q
				continue
			case "## Exercises":
				cur = &e
				continue
			}
		}
		*cur = append(*cur, line)
	}
	return strings.TrimSpace(strings.Join(m, "\n")), strings.Join(q, "\n"), strings.Join(e, "\n")
}

// subsections splits on "### " headings, outside code fences.
func subsections(text string) [][2]string {
	var out [][2]string
	var title string
	var body []string
	inFence, open := false, false
	flush := func() {
		if open {
			out = append(out, [2]string{title, strings.TrimSpace(strings.Join(body, "\n"))})
		}
	}
	for _, line := range strings.Split(text, "\n") {
		t := strings.TrimSpace(line)
		if strings.HasPrefix(t, "```") {
			inFence = !inFence
		}
		if !inFence && strings.HasPrefix(t, "### ") {
			flush()
			title, body, open = strings.TrimSpace(strings.TrimPrefix(t, "### ")), nil, true
			continue
		}
		if open {
			body = append(body, line)
		}
	}
	flush()
	return out
}

func parseQuiz(text string) ([]QuizQuestion, error) {
	var out []QuizQuestion
	for n, sec := range subsections(text) {
		q := QuizQuestion{ID: "Q" + strconv.Itoa(n+1), Question: sec[0], Answer: -1}
		var expl []string
		inExpl := false
		for _, line := range strings.Split(sec[1], "\n") {
			t := strings.TrimSpace(line)
			switch {
			case inExpl:
				expl = append(expl, line)
			case strings.HasPrefix(t, "- [ ] "):
				q.Options = append(q.Options, strings.TrimSpace(t[6:]))
			case strings.HasPrefix(t, "- [x] "), strings.HasPrefix(t, "- [X] "):
				if q.Answer >= 0 {
					return nil, fmt.Errorf("quiz %s has more than one right answer", q.ID)
				}
				q.Answer = len(q.Options)
				q.Options = append(q.Options, strings.TrimSpace(t[6:]))
			case strings.HasPrefix(t, "Explanation:"):
				inExpl = true
				expl = append(expl, strings.TrimSpace(strings.TrimPrefix(t, "Explanation:")))
			}
		}
		q.Explanation = strings.TrimSpace(strings.Join(expl, "\n"))
		if len(q.Options) < 2 || q.Answer < 0 || q.Explanation == "" {
			return nil, fmt.Errorf("quiz %s needs two or more options, one marked [x], and an Explanation", q.ID)
		}
		out = append(out, q)
	}
	return out, nil
}

func parseExercises(text string) ([]LessonExercise, error) {
	var out []LessonExercise
	for n, sec := range subsections(text) {
		ex := LessonExercise{ID: "E" + strconv.Itoa(n+1), Title: sec[0]}
		if m := exerciseHeading.FindStringSubmatch(sec[0]); m != nil {
			ex.ID, ex.Title = m[1], m[2]
		}
		var task, rubric []string
		inRubric := false
		for _, line := range strings.Split(sec[1], "\n") {
			t := strings.TrimSpace(line)
			switch {
			case inRubric:
				rubric = append(rubric, line)
			case strings.HasPrefix(t, "Kind:") && ex.Kind == "":
				ex.Kind = strings.TrimSpace(strings.TrimPrefix(t, "Kind:"))
			case strings.HasPrefix(t, "Good answer:"):
				inRubric = true
				rubric = append(rubric, strings.TrimSpace(strings.TrimPrefix(t, "Good answer:")))
			default:
				task = append(task, line)
			}
		}
		ex.Task = strings.TrimSpace(strings.Join(task, "\n"))
		ex.Rubric = strings.TrimSpace(strings.Join(rubric, "\n"))
		if !containsString(exerciseKinds, ex.Kind) || ex.Task == "" || ex.Rubric == "" {
			return nil, fmt.Errorf("exercise %s needs Kind (one of %v), a task and a Good answer", ex.ID, exerciseKinds)
		}
		out = append(out, ex)
	}
	return out, nil
}

// loadLesson returns one complete lesson, with its neighbours in the subject.
func loadLesson(root, id string) (Lesson, error) {
	areas, err := loadCurriculum(root)
	if err != nil {
		return Lesson{}, err
	}
	parts := strings.Split(id, "/")
	if len(parts) != 3 {
		return Lesson{}, errLessonUnknown
	}
	var area *CurriculumArea
	var subject *CurriculumSubject
	for ai := range areas {
		if areas[ai].ID == parts[0] {
			area = &areas[ai]
			for si := range area.Subjects {
				if area.Subjects[si].ID == parts[1] {
					subject = &area.Subjects[si]
				}
			}
		}
	}
	if area == nil || subject == nil {
		return Lesson{}, errLessonUnknown
	}
	h, body, err := readLessonFile(root, id)
	if err != nil {
		return Lesson{}, err
	}
	main, quizText, exText := splitLessonSections(body)
	quiz, err := parseQuiz(quizText)
	if err != nil {
		return Lesson{}, fmt.Errorf("%s: %w", id, err)
	}
	exercises, err := parseExercises(exText)
	if err != nil {
		return Lesson{}, fmt.Errorf("%s: %w", id, err)
	}
	l := Lesson{
		ID: id, Area: area.ID, AreaTitle: area.Title, Subject: subject.ID, SubjectTitle: subject.Title,
		Title: h.Title, Level: h.Level, Minutes: h.Minutes, Summary: h.Summary,
		Objectives: nonNil(h.Objectives), Prerequisites: nonNil(h.Prerequisites), Environments: nonNil(h.Environments),
		References: h.References, Supplementary: h.Supplementary,
		Body: scrubString(main), Quiz: quiz, Exercises: exercises,
	}
	if l.Supplementary == nil {
		l.Supplementary = []OfficialRef{}
	}
	if l.Quiz == nil {
		l.Quiz = []QuizQuestion{}
	}
	if l.Exercises == nil {
		l.Exercises = []LessonExercise{}
	}
	for i, s := range subject.Lessons {
		if s.ID == id {
			if i > 0 {
				l.Previous = subject.Lessons[i-1].ID
			}
			if i+1 < len(subject.Lessons) {
				l.Next = subject.Lessons[i+1].ID
			}
		}
	}
	return l, nil
}

func nonNil(v []string) []string {
	if v == nil {
		return []string{}
	}
	return v
}

// ---- progress --------------------------------------------------------------

// LessonProgress is the learner's state for one lesson.
type LessonProgress struct {
	Status    string    `json:"status"`
	QuizScore *int      `json:"quiz_score,omitempty"`
	QuizTotal int       `json:"quiz_total,omitempty"`
	Updated   time.Time `json:"updated"`
}

// LearnProgress is the whole progress file.
type LearnProgress struct {
	Environment string                    `json:"environment"`
	Lessons     map[string]LessonProgress `json:"lessons"`
}

type progressStore struct {
	mu   sync.Mutex
	path string
}

func learnProgressPath() string {
	if p := strings.TrimSpace(os.Getenv("LEARN_PROGRESS_FILE")); p != "" {
		return p
	}
	home, err := os.UserHomeDir()
	if err != nil || home == "" {
		return ""
	}
	return filepath.Join(home, ".dbplat", "learn-progress.json")
}

func (s *progressStore) load() (LearnProgress, error) {
	p := LearnProgress{Environment: "macos", Lessons: map[string]LessonProgress{}}
	if s.path == "" {
		return p, errors.New("no home directory for learning progress (set LEARN_PROGRESS_FILE)")
	}
	data, err := readCapped(s.path, maxProgressBytes)
	if err != nil {
		if errors.Is(err, errLessonUnknown) { // no file yet
			return p, nil
		}
		return p, err
	}
	if err := json.Unmarshal(data, &p); err != nil {
		return LearnProgress{Environment: "macos", Lessons: map[string]LessonProgress{}}, fmt.Errorf("progress file is not valid JSON: %w", err)
	}
	if p.Lessons == nil {
		p.Lessons = map[string]LessonProgress{}
	}
	if !containsString(learnEnvs, p.Environment) {
		p.Environment = "macos"
	}
	return p, nil
}

// save writes atomically: a temporary file in the same folder, then rename.
func (s *progressStore) save(p LearnProgress) error {
	data, err := json.MarshalIndent(p, "", "  ")
	if err != nil {
		return err
	}
	if len(data) > maxProgressBytes {
		return errors.New("progress file would exceed its size limit")
	}
	dir := filepath.Dir(s.path)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, ".learn-progress-*.tmp")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	if err := tmp.Chmod(0o600); err != nil {
		tmp.Close()
		return err
	}
	if _, err := tmp.Write(data); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return os.Rename(tmp.Name(), s.path)
}

// progressUpdate is the PUT body: an environment, a lesson change, or both.
type progressUpdate struct {
	Environment string `json:"environment,omitempty"`
	Lesson      string `json:"lesson,omitempty"`
	Status      string `json:"status,omitempty"` // started | completed | review | reset
	QuizScore   *int   `json:"quiz_score,omitempty"`
	QuizTotal   int    `json:"quiz_total,omitempty"`
}

func (s *progressStore) apply(root string, u progressUpdate, now time.Time) (LearnProgress, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	p, err := s.load()
	if err != nil {
		return p, err
	}
	if u.Environment == "" && u.Lesson == "" {
		return p, errors.New("nothing to update: give environment and/or lesson")
	}
	if u.Environment != "" {
		if !containsString(learnEnvs, u.Environment) {
			return p, fmt.Errorf("environment must be one of %v", learnEnvs)
		}
		p.Environment = u.Environment
	}
	if u.Lesson != "" {
		if _, err := lessonPath(root, u.Lesson); err != nil {
			return p, errLessonUnknown
		}
		switch {
		case u.Status == "reset":
			delete(p.Lessons, u.Lesson)
		case containsString(progressStatuses, u.Status):
			if u.QuizScore != nil && (*u.QuizScore < 0 || u.QuizTotal < 1 || *u.QuizScore > u.QuizTotal || u.QuizTotal > 100) {
				return p, errors.New("quiz_score must be between 0 and quiz_total (1-100)")
			}
			entry := p.Lessons[u.Lesson]
			entry.Status, entry.Updated = u.Status, now.UTC()
			if u.QuizScore != nil {
				score := *u.QuizScore
				entry.QuizScore, entry.QuizTotal = &score, u.QuizTotal
			}
			p.Lessons[u.Lesson] = entry
		default:
			return p, fmt.Errorf("status must be one of %v or reset", progressStatuses)
		}
	}
	if err := s.save(p); err != nil {
		return p, err
	}
	return p, nil
}

// ---- routes ------------------------------------------------------------------

func registerCurriculumRoutes(r *gin.Engine, store *progressStore) {
	r.GET("/api/v1/learn/curriculum", func(c *gin.Context) {
		areas, err := loadCurriculum(curriculumRoot())
		if err != nil {
			c.JSON(http.StatusNotFound, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusOK, gin.H{"areas": areas})
	})
	r.GET("/api/v1/learn/lesson", func(c *gin.Context) {
		lesson, err := loadLesson(curriculumRoot(), strings.TrimSpace(c.Query("id")))
		if err != nil {
			status := http.StatusInternalServerError
			if errors.Is(err, errLessonUnknown) || errors.Is(err, errNoCurriculum) {
				status = http.StatusNotFound
			}
			c.JSON(status, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusOK, lesson)
	})
	r.GET("/api/v1/learn/progress", func(c *gin.Context) {
		store.mu.Lock()
		p, err := store.load()
		store.mu.Unlock()
		if err != nil {
			c.JSON(http.StatusServiceUnavailable, gin.H{"error": err.Error(), "progress": p})
			return
		}
		c.JSON(http.StatusOK, p)
	})
	r.PUT("/api/v1/learn/progress", func(c *gin.Context) {
		c.Request.Body = http.MaxBytesReader(c.Writer, c.Request.Body, maxProgressBody)
		var u progressUpdate
		dec := json.NewDecoder(c.Request.Body)
		dec.DisallowUnknownFields()
		if err := dec.Decode(&u); err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"error": "invalid request body"})
			return
		}
		p, err := store.apply(curriculumRoot(), u, time.Now())
		if err != nil {
			status := http.StatusBadRequest
			if errors.Is(err, errLessonUnknown) {
				status = http.StatusNotFound
			}
			c.JSON(status, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusOK, p)
	})
}
