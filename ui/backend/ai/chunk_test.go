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
