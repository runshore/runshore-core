# RunShore LEARN content

The LEARN tab's structured lessons. The backend serves them read-only
(`ui/backend/ai/learn_curriculum.go`); the "Ask AI" and "Check my answer"
buttons use tutor mode (`ui/backend/ai/teaching.go`).

```
learning/
  curriculum/
    curriculum.yaml                 areas and subjects, each with its official documentation
    <area>/<subject>/NN-slug.md     one lesson per file, in NN order
```

A subject with no lesson files is shown as "planned". Lesson ids are
`<area>/<subject>/NN-slug` (lowercase letters, digits and hyphens).

## Lesson file

```markdown
---
title: Short title
level: beginner            # beginner | intermediate | advanced
minutes: 25
summary: One line shown in the lesson list.
objectives:
  - What the learner will be able to do
prerequisites:
  - Earlier lesson titles or skills
environments: [macos, linux]   # only if the lesson has ::: macos / ::: linux blocks
references:                     # official documentation only (owner or maintainer)
  - title: Page title
    owner: Who publishes it
    url: https://...            # https, the specific page, checked before adding
    note: optional
supplementary:                  # optional, shown as "not official"
  - title: ...
    owner: ...
    url: https://...
---

# Title

Body in Markdown. Platform-specific parts go in blocks the learner's
macOS / Linux / Compare choice filters:

::: macos
Text and commands for macOS.
:::

::: linux
Text and commands for Linux.
:::

## Quiz

### Question text?
- [ ] wrong option
- [x] the one right option
- [ ] wrong option
Explanation: why the right option is right.

## Exercises

### E1. Exercise title
Kind: read-only              # read-only | configuration | state-changing | destructive
The task, in Markdown.
Good answer: marking notes for the tutor. Never sent to the browser.
```

## Rules for content

- Explain in original words and use original examples; do not copy documentation.
- Every reference is the product owner's or maintainer's own documentation,
  the specific page, and the link has been checked. Never invent a URL.
- Every command is classified (read-only, configuration change,
  state-changing, destructive); exercises prefer read-only work on
  disposable systems.
- "In RunShore" sections describe only what the repository shows, with the
  file path; anything else is labelled as a suggestion.
- Release bundles include only files listed in `knowledge/manifest.txt`:
  add each new lesson there.

`go test ./ai/` checks every lesson: header, references, quiz, exercises
and macOS/Linux blocks.
