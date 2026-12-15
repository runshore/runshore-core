#!/usr/bin/env bash
# rag-m2-02-chunker.sh - RunShore RAG M2, step 2.2: the chunker (pure Go, not wired into Ask AI).
# WHERE TO RUN: Mac (Terminal). Repo: ~/runshore-v2-containerd, branch work/containerd-runtime.
# WHAT IT DOES:
#   1. Adds TWO new files in ui/backend/ai/: chunk.go (the chunker) and chunk_test.go (its tests).
#      knowledge.go / tools.go are NOT touched, so Ask AI behaviour does not change.
#   2. Runs gofmt, go vet, go test ./ai/, go build and the full go test ./... . Any failure:
#      the new files are removed (or the backup restored) and nothing is committed.
#   3. Writes the chunking statistics to docs/ai/retrieval/m2-chunking-stats.md.
#   4. If every check passes, commits only the M2 step 2.1 + 2.2 files (local commit, no push).
# Every command is printed with "$ " before it runs. No secrets are read or printed.

set -u
REPO="${REPO:-$HOME/runshore-v2-containerd}"
BACKEND="$REPO/ui/backend"
AIDIR="$BACKEND/ai"
CHUNK="$AIDIR/chunk.go"
CHUNKT="$AIDIR/chunk_test.go"
STATS="$REPO/docs/ai/retrieval/m2-chunking-stats.md"
LOGDIR="$REPO/logs/rag"
LOG="$LOGDIR/m2-02-chunker.log"
TS="$(date +%Y%m%d-%H%M%S)"
BK="$LOGDIR/backups/$TS"
SELF_DEST="$REPO/tools/rag-m2-02-chunker.sh"
AUTHOR_NAME="RunShore"
AUTHOR_EMAIL="linick@runshore.co.uk"

say() { printf '\n=== %s ===\n' "$*"; }
run() { printf '$ %s\n' "$*"; eval "$@"; }
g()   { git -C "$REPO" "$@"; }

echo "RunShore RAG M2 - step 2.2: chunker (chunk.go + chunk_test.go)"
echo "Run on: Mac. Repo: $REPO"
echo "Adds:   ui/backend/ai/chunk.go, ui/backend/ai/chunk_test.go, docs/ai/retrieval/m2-chunking-stats.md"
echo "Ask AI behaviour: unchanged (the chunker is not called by any existing code)."
[ -d "$REPO/.git" ] || { echo "ERROR: $REPO is not a git repo. Nothing done."; exit 1; }
BRANCH="$(g rev-parse --abbrev-ref HEAD)"
[ "$BRANCH" = "work/containerd-runtime" ] || { echo "ERROR: on branch '$BRANCH', expected work/containerd-runtime. Nothing done."; exit 1; }
command -v go >/dev/null 2>&1 || { echo "ERROR: go not found on PATH. Nothing done."; exit 1; }
printf 'Continue? (Type y and Enter. Do not paste other commands while this waits.) '
read -r ans
[ "$ans" = "y" ] || { echo "Stopped. Nothing done."; exit 0; }

mkdir -p "$LOGDIR" "$BK" "$REPO/tools" "$REPO/docs/ai/retrieval"
exec > >(tee "$LOG") 2>&1

SRC="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
if [ "$SRC" != "$SELF_DEST" ] && ! cmp -s "$SRC" "$SELF_DEST" 2>/dev/null; then
  cp "$SRC" "$SELF_DEST" && chmod +x "$SELF_DEST"
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

say "1. Inspect (read-only): no name clash with existing code"
run "ls '$AIDIR' | grep -c '\.go$'"
CLASH="$(grep -l -E 'func chunkFile|type knowledgeChunk|chunkMaxChars|chunkMinChars|func splitBlocks|func headingLevel|func isFenceLine' "$AIDIR"/*.go 2>/dev/null | grep -v -E '/chunk(_test)?\.go$' || true)"
if [ -n "$CLASH" ]; then echo "ERROR: these files already define chunker names: $CLASH"; echo "Nothing changed."; exit 1; fi
echo "No clash."
run "git -C '$REPO' status --short -- ui/backend/ai | head -20"

say "2. Write the two new files (backup first; skip if identical)"
cat > "$STAGE/chunk.go" <<'GOEOF'
package ai

// chunk.go - RunShore RAG M2 (ADR-003), step 2.2: split knowledge files into
// retrieval chunks.
//
// This file is NOT used by Ask AI yet. search_runbooks and knowledge.go are
// unchanged, so Ask AI behaviour does not change. The index builder (step 2.3)
// and hybrid search (M3) will call these functions.
//
// What a chunk is: a piece of one knowledge file, small enough to embed and
// big enough to mean something on its own. Rules, in order:
//  1. Markdown is split at headings (# to ######), but a "#" line inside a
//     fenced code block (``` or ~~~) is a shell comment, not a heading.
//  2. A section smaller than chunkMinChars is merged into the next section
//     (its heading line is kept in the text) while the result stays within
//     chunkMaxChars. A small last section is merged into the one before it.
//  3. A section bigger than chunkMaxChars is split at paragraph breaks
//     (blank lines outside code fences). One block still too big is split at
//     line boundaries, and one line still too big at a rune boundary.
//  4. Every chunk has a stable ID (file + heading path + ordinal) and a
//     SHA-256 hash of what would be embedded. The ID survives edits elsewhere
//     in the file; the hash changes only when this chunk's own text changes,
//     so the index builder re-embeds only changed chunks.
//
// Non-Markdown files (support scripts, learning files) are packed by blank-line
// blocks under the same size limits, with no headings.

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"path"
	"strings"
	"unicode/utf8"
)

const (
	// chunkMinChars: smaller chunks are merged with a neighbour.
	chunkMinChars = 200
	// chunkMaxChars: about 400-500 tokens, inside the 512-token window of the
	// planned bge-small-en-v1.5 model, with room for the heading path.
	chunkMaxChars = 1500
)

// knowledgeChunk is one retrievable piece of one file.
type knowledgeChunk struct {
	ID        string // stable: <file>#<heading path>#<ordinal>
	Source    string // knowledge-relative file path, e.g. docs/architecture/00-INDEX.md
	Heading   string // heading path, e.g. "Install > Prerequisites"; empty for non-Markdown
	LineStart int    // 1-based, inclusive
	LineEnd   int    // 1-based, inclusive
	Text      string // body shown to the user and used for lexical search
	Hash      string // SHA-256 (hex) of EmbedText(); changes only when it changes
}

// EmbedText is exactly what gets embedded and hashed: the heading path gives
// the model the context that a body paragraph alone may not carry.
func (c knowledgeChunk) EmbedText() string {
	if c.Heading == "" {
		return c.Text
	}
	return c.Heading + "\n\n" + c.Text
}

// chunkFile splits one file. Markdown (.md) is split by headings; anything else
// is packed by blank-line blocks.
func chunkFile(source, text string) []knowledgeChunk {
	text = strings.ReplaceAll(text, "\r\n", "\n")
	if strings.EqualFold(path.Ext(source), ".md") {
		return finishChunks(source, packItems(markdownItems(text)))
	}
	blocks := splitBlocks(strings.Split(text, "\n"), 1)
	return finishChunks(source, packItems(splitOversized(chunkItem{blocks: blocks, size: blocksSize(blocks)})))
}

// ---- parsing ---------------------------------------------------------------

type chunkBlock struct {
	text       string
	start, end int
}

// chunkItem is a run of blocks that lives under one heading path.
type chunkItem struct {
	path        string // heading path of the first section in the item
	headingLine string // the section's own heading line; kept when merged into another chunk
	headingNo   int    // 1-based line number of headingLine
	blocks      []chunkBlock
	size        int
}

func blocksSize(blocks []chunkBlock) int {
	n := 0
	for i, b := range blocks {
		n += utf8.RuneCountInString(b.text)
		if i > 0 {
			n += 2 // blank line between blocks
		}
	}
	return n
}

func isFenceLine(line string) bool {
	t := strings.TrimSpace(line)
	return strings.HasPrefix(t, "```") || strings.HasPrefix(t, "~~~")
}

// headingLevel returns the level and text of an ATX heading line, or 0.
func headingLevel(line string) (int, string) {
	n := 0
	for n < len(line) && line[n] == '#' {
		n++
	}
	if n == 0 || n > 6 {
		return 0, ""
	}
	rest := line[n:]
	if rest != "" && rest[0] != ' ' && rest[0] != '\t' {
		return 0, "" // "#hashtag" or "#!/bin/sh" is not a heading
	}
	return n, strings.TrimSpace(strings.TrimRight(strings.TrimSpace(rest), "#"))
}

// splitBlocks groups lines into blocks: paragraphs separated by blank lines,
// with each fenced code block kept as one block. firstLine is the 1-based line
// number of lines[0].
func splitBlocks(lines []string, firstLine int) []chunkBlock {
	var out []chunkBlock
	var cur []string
	curStart := 0
	inFence := false
	flush := func(end int) {
		if len(cur) == 0 {
			return
		}
		text := strings.TrimRight(strings.Join(cur, "\n"), " \t\n")
		if strings.TrimSpace(text) != "" {
			out = append(out, chunkBlock{text: text, start: curStart, end: end})
		}
		cur = nil
	}
	for i, line := range lines {
		no := firstLine + i
		if inFence {
			cur = append(cur, line)
			if isFenceLine(line) {
				inFence = false
				flush(no)
			}
			continue
		}
		if isFenceLine(line) {
			flush(no - 1)
			cur = []string{line}
			curStart = no
			inFence = true
			continue
		}
		if strings.TrimSpace(line) == "" {
			flush(no - 1)
			continue
		}
		if len(cur) == 0 {
			curStart = no
		}
		cur = append(cur, line)
	}
	flush(firstLine + len(lines) - 1)
	return out
}

// markdownItems splits Markdown into one item per section, ignoring "#" lines
// inside code fences, then splits any oversized item.
func markdownItems(text string) []chunkItem {
	lines := strings.Split(text, "\n")
	type section struct {
		path, headingLine string
		first, last       int // line range of the body, 1-based inclusive
	}
	var sections []section
	var stack []string // heading text by level
	cur := section{first: 1}
	inFence := false
	closeSection := func(last int) {
		cur.last = last
		sections = append(sections, cur)
	}
	for i, line := range lines {
		no := i + 1
		if isFenceLine(line) {
			inFence = !inFence
			continue
		}
		if inFence {
			continue
		}
		level, title := headingLevel(line)
		if level == 0 {
			continue
		}
		closeSection(no - 1)
		for len(stack) >= level {
			stack = stack[:len(stack)-1]
		}
		for len(stack) < level-1 {
			stack = append(stack, "")
		}
		stack = append(stack, title)
		var parts []string
		for _, s := range stack {
			if s != "" {
				parts = append(parts, s)
			}
		}
		cur = section{path: strings.Join(parts, " > "), headingLine: strings.TrimSpace(line), first: no + 1}
	}
	closeSection(len(lines))

	var items []chunkItem
	for _, s := range sections {
		if s.last < s.first {
			continue
		}
		blocks := splitBlocks(lines[s.first-1:s.last], s.first)
		if len(blocks) == 0 {
			continue // heading with no body: its title lives on in the children's heading path
		}
		items = append(items, splitOversized(chunkItem{path: s.path, headingLine: s.headingLine, headingNo: s.first - 1, blocks: blocks, size: blocksSize(blocks)})...)
	}
	return items
}

// splitOversized breaks an item bigger than chunkMaxChars into items that each
// fit, at block (paragraph) boundaries first.
func splitOversized(it chunkItem) []chunkItem {
	if it.size <= chunkMaxChars {
		if len(it.blocks) == 0 {
			return nil
		}
		return []chunkItem{it}
	}
	var out []chunkItem
	cur := chunkItem{path: it.path, headingLine: it.headingLine, headingNo: it.headingNo}
	push := func() {
		if len(cur.blocks) > 0 {
			cur.size = blocksSize(cur.blocks)
			out = append(out, cur)
		}
		cur = chunkItem{path: it.path} // continuation parts carry no heading line
	}
	for _, b := range it.blocks {
		for _, piece := range splitBigBlock(b) {
			add := utf8.RuneCountInString(piece.text)
			if len(cur.blocks) > 0 && blocksSize(cur.blocks)+2+add > chunkMaxChars {
				push()
			}
			cur.blocks = append(cur.blocks, piece)
		}
	}
	push()
	return out
}

// splitBigBlock cuts one block larger than chunkMaxChars at line boundaries,
// and a single line larger than chunkMaxChars at a rune boundary.
func splitBigBlock(b chunkBlock) []chunkBlock {
	if utf8.RuneCountInString(b.text) <= chunkMaxChars {
		return []chunkBlock{b}
	}
	var out []chunkBlock
	var cur []string
	curSize, curStart := 0, b.start
	flush := func(end int) {
		if len(cur) > 0 {
			out = append(out, chunkBlock{text: strings.Join(cur, "\n"), start: curStart, end: end})
		}
		cur, curSize = nil, 0
	}
	for i, line := range strings.Split(b.text, "\n") {
		no := b.start + i
		for _, part := range cutRunes(line, chunkMaxChars) {
			n := utf8.RuneCountInString(part)
			if len(cur) > 0 && curSize+1+n > chunkMaxChars {
				flush(no - 1)
				curStart = no
			}
			if len(cur) == 0 {
				curStart = no
			}
			cur = append(cur, part)
			curSize += n + 1
		}
	}
	flush(b.end)
	return out
}

func cutRunes(s string, max int) []string {
	if utf8.RuneCountInString(s) <= max {
		return []string{s}
	}
	var out []string
	r := []rune(s)
	for len(r) > max {
		out = append(out, string(r[:max]))
		r = r[max:]
	}
	return append(out, string(r))
}

// ---- packing ---------------------------------------------------------------

// mergeInto appends next to cur (keeping next's heading line as text).
func mergeInto(cur *chunkItem, next chunkItem) {
	if next.headingLine != "" {
		cur.blocks = append(cur.blocks, chunkBlock{text: next.headingLine, start: next.headingNo, end: next.headingNo})
	}
	cur.blocks = append(cur.blocks, next.blocks...)
	cur.size = blocksSize(cur.blocks)
}

// packItems merges small neighbours. Forward pass: a chunk below chunkMinChars
// absorbs the next item if the result fits. Backward fix-up: a small final
// chunk is absorbed by the one before it if the result fits.
func packItems(items []chunkItem) []chunkItem {
	var out []chunkItem
	for _, it := range items {
		if len(out) > 0 {
			last := &out[len(out)-1]
			if last.size < chunkMinChars && last.size+2+it.size+utf8.RuneCountInString(it.headingLine)+1 <= chunkMaxChars {
				mergeInto(last, it)
				continue
			}
		}
		out = append(out, it)
	}
	if n := len(out); n >= 2 && out[n-1].size < chunkMinChars {
		prev, tail := out[n-2], out[n-1]
		if prev.size+2+tail.size+utf8.RuneCountInString(tail.headingLine)+1 <= chunkMaxChars {
			mergeInto(&prev, tail)
			out = append(out[:n-2], prev)
		}
	}
	return out
}

// ---- output ----------------------------------------------------------------

func slugForID(s string) string {
	var b strings.Builder
	prevDash := false
	for _, r := range strings.ToLower(s) {
		if (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') {
			b.WriteRune(r)
			prevDash = false
		} else if !prevDash && b.Len() > 0 {
			b.WriteByte('-')
			prevDash = true
		}
	}
	return strings.Trim(b.String(), "-")
}

// finishChunks assigns IDs and hashes. The ordinal counts earlier chunks with
// the same file and heading path, so inserting a section elsewhere does not
// rename this chunk.
func finishChunks(source string, items []chunkItem) []knowledgeChunk {
	seen := map[string]int{}
	out := make([]knowledgeChunk, 0, len(items))
	for _, it := range items {
		if len(it.blocks) == 0 {
			continue
		}
		parts := make([]string, len(it.blocks))
		for i, b := range it.blocks {
			parts[i] = b.text
		}
		c := knowledgeChunk{
			Source:    source,
			Heading:   it.path,
			LineStart: it.blocks[0].start,
			LineEnd:   it.blocks[len(it.blocks)-1].end,
			Text:      strings.Join(parts, "\n\n"),
		}
		key := source + "#" + slugForID(it.path)
		c.ID = fmt.Sprintf("%s#%d", key, seen[key])
		seen[key]++
		sum := sha256.Sum256([]byte(c.EmbedText()))
		c.Hash = hex.EncodeToString(sum[:])
		out = append(out, c)
	}
	return out
}
GOEOF
cat > "$STAGE/chunk_test.go" <<'GOEOF'
package ai

import (
	"fmt"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strings"
	"testing"
	"unicode/utf8"
)

// chunk_test.go - RunShore RAG M2 step 2.2: tests for chunk.go. Nothing here
// touches Ask AI behaviour; it checks the chunker on small inputs and on the
// real knowledge bundle (the files listed in knowledge/manifest.txt).

func repeatLine(s string, n int) string {
	return strings.TrimRight(strings.Repeat(s+"\n", n), "\n")
}

func TestChunkIgnoresHashLinesInsideCodeFences(t *testing.T) {
	text := "# Install\n\n" + strings.Repeat("Intro words. ", 30) + "\n\n```bash\n# this is a shell comment\n## not a heading either\necho hi\n```\n\nAfter the fence.\n"
	chunks := chunkFile("docs/a.md", text)
	if len(chunks) != 1 {
		t.Fatalf("want 1 chunk (fence kept whole), got %d: %+v", len(chunks), chunks)
	}
	if chunks[0].Heading != "Install" {
		t.Fatalf("heading = %q, want Install", chunks[0].Heading)
	}
	if !strings.Contains(chunks[0].Text, "# this is a shell comment") {
		t.Fatal("shell comment inside the fence was lost")
	}
}

func TestChunkHeadingPathAndHashtagIsNotHeading(t *testing.T) {
	body := strings.Repeat("Some body text that is long enough to stand alone. ", 6)
	text := "# Top\n\n## Child\n\n" + body + "\n\n#hashtag is not a heading, nor is #!/bin/sh\n"
	chunks := chunkFile("docs/a.md", text)
	if len(chunks) != 1 || chunks[0].Heading != "Top > Child" {
		t.Fatalf("got %+v", chunks)
	}
	if !strings.Contains(chunks[0].Text, "#hashtag") {
		t.Fatal("#hashtag line was treated as a heading")
	}
}

func TestChunkMergesTinySectionsAndKeepsTheirHeading(t *testing.T) {
	text := "# A\n\nshort one.\n\n## B\n\nshort two.\n\n## C\n\n" + strings.Repeat("Longer body text for C. ", 12) + "\n"
	chunks := chunkFile("docs/a.md", text)
	if len(chunks) != 1 {
		t.Fatalf("want tiny sections merged into 1 chunk, got %d", len(chunks))
	}
	for _, want := range []string{"short one.", "## B", "short two.", "## C"} {
		if !strings.Contains(chunks[0].Text, want) {
			t.Fatalf("merged chunk lost %q:\n%s", want, chunks[0].Text)
		}
	}
	if chunks[0].Heading != "A" {
		t.Fatalf("heading = %q, want A", chunks[0].Heading)
	}
}

func TestChunkSplitsOversizedAtParagraphs(t *testing.T) {
	var paras []string
	for i := 0; i < 12; i++ {
		paras = append(paras, fmt.Sprintf("Paragraph %d. ", i)+strings.Repeat("word ", 50))
	}
	text := "# Big\n\n" + strings.Join(paras, "\n\n") + "\n"
	chunks := chunkFile("docs/big.md", text)
	if len(chunks) < 2 {
		t.Fatalf("want an oversized section split, got %d chunk", len(chunks))
	}
	for _, c := range chunks {
		if n := utf8.RuneCountInString(c.Text); n > chunkMaxChars {
			t.Fatalf("chunk %s has %d chars > %d", c.ID, n, chunkMaxChars)
		}
		if !strings.HasPrefix(strings.TrimSpace(c.Text), "Paragraph") || strings.HasSuffix(strings.TrimSpace(c.Text), "wor") {
			t.Fatalf("chunk %s was cut inside a paragraph:\n%s", c.ID, c.Text)
		}
		if c.Heading != "Big" {
			t.Fatalf("continuation chunk lost its heading path: %q", c.Heading)
		}
	}
	if chunks[0].ID == chunks[1].ID {
		t.Fatal("parts of one section share an ID")
	}
}

func TestChunkSplitsHugeBlockAndHugeLine(t *testing.T) {
	text := "# Code\n\n```text\n" + repeatLine(strings.Repeat("x", 100), 40) + "\n```\n\n# Line\n\n" + strings.Repeat("y", chunkMaxChars*2+10) + "\n"
	for _, c := range chunkFile("docs/code.md", text) {
		if n := utf8.RuneCountInString(c.Text); n > chunkMaxChars {
			t.Fatalf("chunk %s has %d chars > %d", c.ID, n, chunkMaxChars)
		}
	}
}

func TestChunkIDsAreStableAndHashesTrackContent(t *testing.T) {
	sec := func(name, extra string) string {
		return "## " + name + "\n\n" + strings.Repeat(name+" body sentence. ", 20) + extra + "\n\n"
	}
	base := "# Doc\n\n" + sec("One", "") + sec("Two", "") + sec("Three", "")
	a := chunkFile("docs/s.md", base)
	b := chunkFile("docs/s.md", base)
	if fmt.Sprint(a) != fmt.Sprint(b) {
		t.Fatal("chunking is not deterministic")
	}
	byID := func(cs []knowledgeChunk) map[string]string {
		m := map[string]string{}
		for _, c := range cs {
			if _, dup := m[c.ID]; dup {
				t.Fatalf("duplicate ID %s", c.ID)
			}
			m[c.ID] = c.Hash
		}
		return m
	}
	orig := byID(a)

	// Edit only section Two: same IDs, only Two's hash changes.
	edited := byID(chunkFile("docs/s.md", "# Doc\n\n"+sec("One", "")+sec("Two", " EDITED")+sec("Three", "")))
	if len(edited) != len(orig) {
		t.Fatalf("edit changed the chunk count: %d -> %d", len(orig), len(edited))
	}
	changed := 0
	for id, h := range orig {
		eh, ok := edited[id]
		if !ok {
			t.Fatalf("ID %s disappeared after an unrelated edit", id)
		}
		if eh != h {
			changed++
			if !strings.Contains(id, "two") {
				t.Fatalf("hash of %s changed but only Two was edited", id)
			}
		}
	}
	if changed != 1 {
		t.Fatalf("want exactly 1 changed hash, got %d", changed)
	}

	// Insert a new section before the others: existing IDs keep their names.
	inserted := byID(chunkFile("docs/s.md", "# Doc\n\n"+sec("Zero", "")+sec("One", "")+sec("Two", "")+sec("Three", "")))
	for id, h := range orig {
		if inserted[id] != h {
			t.Fatalf("inserting a section changed or removed %s", id)
		}
	}
}

func TestChunkSameHeadingTwiceGetsOrdinals(t *testing.T) {
	body := strings.Repeat("Body text that is long enough to be its own chunk. ", 6)
	text := "# Doc\n\n## Notes\n\n" + body + "\n\n## Notes\n\n" + body + " second\n"
	chunks := chunkFile("docs/n.md", text)
	if len(chunks) != 2 || chunks[0].ID == chunks[1].ID {
		t.Fatalf("want 2 chunks with different IDs, got %+v", chunks)
	}
}

func TestChunkNonMarkdownAndEmpty(t *testing.T) {
	if got := chunkFile("docs/empty.md", " \n\n"); len(got) != 0 {
		t.Fatalf("empty file gave %d chunks", len(got))
	}
	script := "#!/bin/sh\n# comment, not a heading\n" + strings.Repeat("echo line of the script that is a bit long\n", 60)
	chunks := chunkFile("support/x.sh", script)
	if len(chunks) < 2 {
		t.Fatalf("a long script should be packed into several chunks, got %d", len(chunks))
	}
	for _, c := range chunks {
		if c.Heading != "" {
			t.Fatalf("non-Markdown chunk has a heading %q", c.Heading)
		}
		if utf8.RuneCountInString(c.Text) > chunkMaxChars {
			t.Fatalf("script chunk too big: %s", c.ID)
		}
	}
	if !strings.Contains(chunks[0].Text, "#!/bin/sh") {
		t.Fatal("shebang line lost")
	}
}

func TestChunkWindowsLineEndings(t *testing.T) {
	a := chunkFile("docs/w.md", "# T\r\n\r\n"+strings.Repeat("text ", 60)+"\r\n")
	b := chunkFile("docs/w.md", "# T\n\n"+strings.Repeat("text ", 60)+"\n")
	if len(a) != 1 || len(b) != 1 || a[0].Hash != b[0].Hash {
		t.Fatal("CRLF and LF files must produce the same chunk hash")
	}
}

// TestChunkKnowledgeBundle runs the chunker over every file listed in
// knowledge/manifest.txt and checks the properties the index builder relies on:
// size limit, unique IDs, valid line ranges, and that no text is lost.
// RAG_CHUNK_REPORT=<path> also writes a Markdown statistics report.
func TestChunkKnowledgeBundle(t *testing.T) {
	repoRoot := filepath.Clean(filepath.Join("..", "..", ".."))
	entries := readManifest(t, repoRoot)

	ids := map[string]string{}
	var sizes []int
	files, emptyFiles, totalChunks, totalChars := 0, 0, 0, 0
	for _, entry := range entries {
		data, err := os.ReadFile(filepath.Join(repoRoot, filepath.FromSlash(entry)))
		if err != nil {
			continue // missing files are reported by the retrieval harness
		}
		files++
		src := strings.ReplaceAll(string(data), "\r\n", "\n")
		chunks := chunkFile(entry, src)
		if len(chunks) == 0 {
			emptyFiles++
		}
		nLines := strings.Count(src, "\n") + 1
		var joined strings.Builder
		for _, c := range chunks {
			if prev, dup := ids[c.ID]; dup {
				t.Fatalf("duplicate chunk ID %s (also %s)", c.ID, prev)
			}
			ids[c.ID] = entry
			n := utf8.RuneCountInString(c.Text)
			if n == 0 || strings.TrimSpace(c.Text) == "" {
				t.Fatalf("%s: empty chunk", c.ID)
			}
			if n > chunkMaxChars {
				t.Fatalf("%s: %d chars > %d", c.ID, n, chunkMaxChars)
			}
			if c.LineStart < 1 || c.LineEnd < c.LineStart || c.LineEnd > nLines {
				t.Fatalf("%s: bad line range %d-%d of %d", c.ID, c.LineStart, c.LineEnd, nLines)
			}
			if len(c.Hash) != 64 {
				t.Fatalf("%s: bad hash %q", c.ID, c.Hash)
			}
			sizes = append(sizes, n)
			totalChars += n
			totalChunks++
			joined.WriteString(c.Text)
			joined.WriteByte('\n')
		}
		// No content may be lost: every non-blank line that is not a heading
		// (outside code fences) must appear in some chunk of this file.
		all := joined.String()
		inFence := false
		for i, line := range strings.Split(src, "\n") {
			if isFenceLine(line) {
				inFence = !inFence
			}
			if strings.TrimSpace(line) == "" {
				continue
			}
			if !inFence && strings.EqualFold(path.Ext(entry), ".md") {
				if lvl, _ := headingLevel(line); lvl > 0 {
					continue
				}
			}
			// Split lines are cut at rune boundaries, so check the first 60 runes.
			probe := strings.TrimRight(line, " \t")
			if r := []rune(probe); len(r) > 60 {
				probe = string(r[:60])
			}
			if !strings.Contains(all, probe) {
				t.Fatalf("%s line %d lost by the chunker: %q", entry, i+1, probe)
			}
		}
	}
	if totalChunks == 0 {
		t.Fatal("no chunks produced from the bundle")
	}

	sort.Ints(sizes)
	pct := func(p float64) int { return sizes[int(float64(len(sizes)-1)*p)] }
	small := 0
	for _, n := range sizes {
		if n < chunkMinChars {
			small++
		}
	}
	report := fmt.Sprintf("# RAG M2 chunking statistics\n\n"+
		"Generated by `RAG_CHUNK_REPORT=... go test ./ai/ -run TestChunkKnowledgeBundle`. Source: files listed in `knowledge/manifest.txt`. Limits: min %d, max %d characters.\n\n"+
		"| Measure | Value |\n|---|---|\n| Files chunked | %d (%d produced no chunk: empty files) |\n| Chunks | %d |\n| Characters in chunks | %d |\n"+
		"| Chunk size median / p90 / p99 / max | %d / %d / %d / %d |\n| Chunks under %d chars | %d |\n| Chunks over %d chars | 0 (enforced) |\n",
		chunkMinChars, chunkMaxChars, files, emptyFiles, totalChunks, totalChars,
		pct(0.5), pct(0.9), pct(0.99), sizes[len(sizes)-1], chunkMinChars, small, chunkMaxChars)
	t.Log("\n" + report)
	if p := strings.TrimSpace(os.Getenv("RAG_CHUNK_REPORT")); p != "" {
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatalf("create report folder: %v", err)
		}
		if err := os.WriteFile(p, []byte(report), 0o644); err != nil {
			t.Fatalf("write report: %v", err)
		}
	}
}

func TestChunkKeepsLastBlockWithoutTrailingNewline(t *testing.T) {
	body := strings.Repeat("Body text that is long enough to be a chunk. ", 6)
	for _, text := range []string{"# T\n\n" + body + "\n\nFINAL-LINE", "# T\n\n" + body + "\n\n```sh\necho FINAL-LINE\n```"} {
		chunks := chunkFile("docs/e.md", text)
		if len(chunks) == 0 || !strings.Contains(chunks[len(chunks)-1].Text, "FINAL-LINE") {
			t.Fatalf("the last block of a file without a trailing newline was lost: %+v", chunks)
		}
	}
	if got := chunkFile("support/e.sh", "echo one\n\necho FINAL-LINE"); len(got) == 0 || !strings.Contains(got[len(got)-1].Text, "FINAL-LINE") {
		t.Fatal("last block lost in a non-Markdown file")
	}
}
GOEOF

CHUNK_EXISTED=0; CHUNKT_EXISTED=0; STATS_EXISTED=0
[ -f "$CHUNK" ] && CHUNK_EXISTED=1
[ -f "$CHUNKT" ] && CHUNKT_EXISTED=1
[ -f "$STATS" ] && STATS_EXISTED=1
[ "$CHUNK_EXISTED" = 1 ] && cp -p "$CHUNK" "$BK/chunk.go"
[ "$CHUNKT_EXISTED" = 1 ] && cp -p "$CHUNKT" "$BK/chunk_test.go"
[ "$STATS_EXISTED" = 1 ] && cp -p "$STATS" "$BK/m2-chunking-stats.md"
for pair in "chunk.go:$CHUNK" "chunk_test.go:$CHUNKT"; do
  name="${pair%%:*}"; dest="${pair#*:}"
  if cmp -s "$STAGE/$name" "$dest" 2>/dev/null; then echo "$name: already up to date."
  else run "cp '$STAGE/$name' '$dest'"; fi
done

rollback() {
  say "FAILED at: $1 - rolling back"
  if [ "$CHUNK_EXISTED" = 1 ]; then run "cp -p '$BK/chunk.go' '$CHUNK'"; else run "rm -f '$CHUNK'"; fi
  if [ "$CHUNKT_EXISTED" = 1 ]; then run "cp -p '$BK/chunk_test.go' '$CHUNKT'"; else run "rm -f '$CHUNKT'"; fi
  if [ "$STATS_EXISTED" = 1 ]; then run "cp -p '$BK/m2-chunking-stats.md' '$STATS'"; else run "rm -f '$STATS'"; fi
  echo "Rolled back. Nothing committed. Log: $LOG"
  command -v pbcopy >/dev/null 2>&1 && pbcopy < "$LOG" && echo "(Output copied to clipboard - paste it into the chat.)"
  exit 1
}

say "3. Checks: gofmt, vet, ai tests, build, full test suite"
OUT="$(cd "$BACKEND" && gofmt -l ai/chunk.go ai/chunk_test.go 2>&1)"; RC=$?
printf '$ gofmt -l ai/chunk.go ai/chunk_test.go\n%s\n' "${OUT:-(clean)}"
{ [ $RC -eq 0 ] && [ -z "$OUT" ]; } || rollback "gofmt"
run "cd '$BACKEND' && go vet ./ai/" || rollback "go vet"
run "cd '$BACKEND' && go test -count=1 ./ai/" || rollback "go test ./ai/"
run "cd '$BACKEND' && go build ./..." || rollback "go build"
run "cd '$BACKEND' && go test -count=1 ./..." || rollback "go test ./... (full suite)"

say "4. Chunking statistics for the deployed bundle"
run "cd '$BACKEND' && RAG_CHUNK_REPORT='$STATS' go test -count=1 -run TestChunkKnowledgeBundle ./ai/" || rollback "statistics run"
run "cat '$STATS'"

say "5. Scan the new files for secret-like text"
if grep -n -i -E 'AKIA[0-9A-Z]{12,}|BEGIN [A-Z ]*PRIVATE KEY|(password|passwd|secret|api[_-]?key)[[:space:]]*[:=]' "$CHUNK" "$CHUNKT" "$STATS"; then rollback "secret scan"; else echo "clean"; fi

say "6. Commit (checks passed - no second prompt)"
CANDIDATES=(
  "ui/backend/ai/chunk.go"
  "ui/backend/ai/chunk_test.go"
  "docs/ai/retrieval/m2-chunking-stats.md"
  "tools/rag-m2-01-hosts.sh"
  "tools/rag-m2-02-chunker.sh"
)
TO_COMMIT=()
for p in "${CANDIDATES[@]}"; do
  [ -e "$REPO/$p" ] || continue
  [ -n "$(g status --porcelain -- "$p")" ] && TO_COMMIT+=("$p")
done
if [ "${#TO_COMMIT[@]}" -eq 0 ]; then
  echo "Nothing to commit: everything is already committed. Done."
else
  MSG="$STAGE/msg.txt"
  cat > "$MSG" <<'EOF_MSG'
RAG M2 step 2.2: chunker (pure Go, not yet used by Ask AI)

chunk.go splits knowledge files into retrieval chunks: headings are ignored
inside code fences, tiny sections are merged, oversized ones are split at
paragraph breaks, and every chunk gets a stable ID and a SHA-256 hash of its
embedded text. chunk_test.go covers the rules and checks that no text is lost
on the deployed bundle. search_runbooks and knowledge.go are unchanged.

Also records the step 2.1 host-facts script and the chunking statistics.
EOF_MSG
  run "git -C '$REPO' add -- ${TO_COMMIT[*]}" || { echo "FAILED: git add. Nothing committed."; exit 1; }
  run "git -C '$REPO' diff --cached --stat -- ${TO_COMMIT[*]}"
  run "git -C '$REPO' -c user.name='$AUTHOR_NAME' -c user.email='$AUTHOR_EMAIL' commit -F '$MSG' -- ${TO_COMMIT[*]}" || { echo "FAILED: git commit. Un-staging."; g reset -q -- "${TO_COMMIT[@]}"; exit 1; }
  IN_COMMIT="$(g show --name-only --format= HEAD | sort)"
  EXPECTED="$(printf '%s\n' "${TO_COMMIT[@]}" | sort)"
  echo "$IN_COMMIT"
  if [ "$IN_COMMIT" != "$EXPECTED" ]; then
    echo "MISMATCH: undoing the commit (files stay on disk)."
    run "git -C '$REPO' reset --soft HEAD~1"
    exit 1
  fi
  echo "OK: exactly ${#TO_COMMIT[@]} file(s)."
  run "git -C '$REPO' log -2 --format='%h %an <%ae> | %s'"
fi
echo "Still staged but NOT committed (left alone):"
run "git -C '$REPO' diff --cached --name-only"
echo "Not pushed. Remote: unchanged."

say "Done. Log: logs/rag/m2-02-chunker.log"
command -v pbcopy >/dev/null 2>&1 && pbcopy < "$LOG" && echo "(Output copied to clipboard - paste it into the chat.)"
exit 0
