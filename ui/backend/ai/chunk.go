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
