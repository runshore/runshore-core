package ai

// teaching.go -- LEARN tutor mode for Ask AI (2026-11-12).
//
// When a chat request carries "learn" (sent by the LEARN tab), the backend
// loads that lesson itself (the browser cannot supply lesson text or marking
// notes), and adds a tutoring section to the system prompt: how to teach,
// the official-documentation policy, the learner's chosen environment
// (macOS, Linux or both) and, for an exercise check, the task and its
// marking notes. Everything else -- the read-only tools, web search, limits
// and approvals -- is unchanged: tutor mode cannot change anything either.

import (
	"errors"
	"fmt"
	"strings"
)

const maxTutorLessonChars = 12000

// LearnContext is the optional "learn" field of a chat request.
type LearnContext struct {
	Lesson      string `json:"lesson"`
	Environment string `json:"environment,omitempty"` // macos | linux | compare
	Mode        string `json:"mode,omitempty"`        // ask (default) | check
	Exercise    string `json:"exercise,omitempty"`    // required for check, e.g. "E1"
}

var errLearnContext = errors.New("invalid learn context")

func environmentLabel(env string) string {
	switch env {
	case "linux":
		return "Linux"
	case "compare":
		return "both macOS and Linux (compare them side by side)"
	default:
		return "macOS"
	}
}

// teachingRules is the shared tutoring behaviour and official-source policy.
const teachingRules = `
TEACHING RULES (LEARN tutor mode)
You are tutoring a learner through a RunShore LEARN lesson. Teach; do not just answer.
1. Explain the concept in your own words first, then introduce the terms it needs and expand every acronym the first time you use it.
2. Give an original, technically correct example (do not copy text from documentation). Walk through it: what each command, flag, argument, line of code or configuration key does.
3. For each important command give: purpose, syntax, the flags used, expected output or behaviour, common errors, risks, and a command to verify the result.
4. Classify every command you show as read-only, configuration change, state-changing or destructive. Never suggest running state-changing or destructive commands against production; prefer a disposable local environment, a container or a test VM.
5. Name common mistakes and how to troubleshoot them.
6. When it helps, say how the subject relates to RunShore. Only describe what RunShore actually does when the read-only tools or repository documents show it; otherwise say it is a suggestion. Keep "general knowledge", "official product behaviour", "RunShore's actual implementation" and "suggestions" clearly separate and labelled.
7. Keep to the learner's level and the lesson's objectives; end with one short question or next step that checks understanding.

OFFICIAL DOCUMENTATION POLICY
- Base technical claims on documentation published by the product's owner or maintainer (for example Apple for macOS, the GNU project for Bash and coreutils, the Linux man-pages and systemd projects for Linux tools, the zsh project for zsh). Name the owner.
- Cite the specific official page, as a full https link, rather than a home page. Use the lesson's official references when they cover the point; if web search is available, use it to find and confirm the specific official page.
- Never invent a URL, page title, citation or product owner. If you cannot confirm an official page, say so plainly and do not present an unofficial page as the authority. Community pages may be offered only when clearly labelled "Supplementary (not official)".
- Many macOS command-line tools are BSD versions documented by their local manual pages: say "run man <command> on your Mac" when Apple publishes no web page for a tool.
- Do not claim macOS and Linux commands behave the same unless you know they do; point out BSD versus GNU differences when they matter.
- Never put credentials, hostnames, IP addresses, account IDs, file paths or other private details into a web search.`

const checkRules = `
EXERCISE CHECK
The learner's message is their answer to the exercise below. Mark it like a supportive instructor:
1. Say what is correct, with the reason.
2. Say what is missing or wrong, why it matters, and what the correct idea is. Point out any unsafe or destructive step.
3. Then give a short model answer.
4. Finish with a verdict line: "Result: correct", "Result: partly correct" or "Result: not yet correct".
Use the marking notes as the standard, but credit any other correct approach. Never claim you ran the learner's commands.`

// learnPromptSection validates the learn context and returns the extra system
// prompt section for it.
func learnPromptSection(lc *LearnContext) (string, error) {
	if lc == nil {
		return "", nil
	}
	env := strings.TrimSpace(lc.Environment)
	if env == "" {
		env = "macos"
	}
	if !containsString(learnEnvs, env) {
		return "", fmt.Errorf("%w: environment must be one of %v", errLearnContext, learnEnvs)
	}
	mode := strings.TrimSpace(lc.Mode)
	if mode == "" {
		mode = "ask"
	}
	if mode != "ask" && mode != "check" {
		return "", fmt.Errorf("%w: mode must be ask or check", errLearnContext)
	}
	lesson, err := loadLesson(curriculumRoot(), strings.TrimSpace(lc.Lesson))
	if err != nil {
		return "", fmt.Errorf("%w: %v", errLearnContext, err)
	}

	var b strings.Builder
	b.WriteString("\n\nLEARN TUTOR MODE\n")
	fmt.Fprintf(&b, "Lesson: %q (%s > %s, level: %s).\n", lesson.Title, lesson.AreaTitle, lesson.SubjectTitle, lesson.Level)
	fmt.Fprintf(&b, "The learner chose to see examples for %s. Use that environment's commands, paths and tools; when comparing, show both and explain each difference.\n", environmentLabel(env))
	if len(lesson.Objectives) > 0 {
		b.WriteString("Lesson objectives:\n")
		for _, o := range lesson.Objectives {
			b.WriteString("- " + o + "\n")
		}
	}
	if len(lesson.References) > 0 {
		b.WriteString("The lesson's official references (owner: title <url>):\n")
		for _, r := range lesson.References {
			fmt.Fprintf(&b, "- %s: %s <%s>\n", r.Owner, r.Title, r.URL)
		}
	}
	b.WriteString(teachingRules)

	body := lesson.Body
	if len([]rune(body)) > maxTutorLessonChars {
		body = string([]rune(body)[:maxTutorLessonChars]) + "\n[lesson text shortened]"
	}
	b.WriteString("\n\nLESSON TEXT (reference material for this conversation)\n<<<LESSON\n")
	b.WriteString(body)
	b.WriteString("\nLESSON>>>")

	if mode == "check" {
		var ex *LessonExercise
		for i := range lesson.Exercises {
			if lesson.Exercises[i].ID == strings.TrimSpace(lc.Exercise) {
				ex = &lesson.Exercises[i]
			}
		}
		if ex == nil {
			return "", fmt.Errorf("%w: exercise %q is not in lesson %s", errLearnContext, lc.Exercise, lesson.ID)
		}
		b.WriteString(checkRules)
		fmt.Fprintf(&b, "\nExercise %s: %s (kind: %s)\nTask:\n%s\nMarking notes (do not quote them verbatim before the learner has answered):\n%s",
			ex.ID, ex.Title, ex.Kind, ex.Task, ex.Rubric)
	}
	return b.String(), nil
}
