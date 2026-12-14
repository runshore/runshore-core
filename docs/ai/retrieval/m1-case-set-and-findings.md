# RunShore RAG M1: case set and lexical baseline


Step 3 ran cleanly on the Mac and matched the test run: hit@5 is 31/32 and MRR is 0.885 over 43 retrieval cases. gofmt, vet, the whole ai package and the build all passed. Git showed the new files as untracked and none ignored; they are now committed.

## Results

|  | Original 12 | Added 31 | All 43 |
| --- | --- | --- | --- |
| Scored (expected source in corpus) | 5 | 27 | 32 |
| hit@5 | 5/5 | 26/27 (96.3%) | 31/32 (96.9%) |
| MRR | 1.000 | 0.864 | 0.885 |
| Out of corpus (not scored) | 5 | 0 | 5 |
| Negative or gap (expect nothing) | 2 | 4 | 6 |

## Interview summary

A short way to describe this work to a recruiter or interviewer:

> I grew the evaluation set from 12 to 43 retrieval cases, covering every database engine and observability tool plus known traps. I wrote the questions in a user's words, not the documents', because reusing the docs' own wording inflates scores. The lexical baseline is hit@5 96.9% and MRR 0.885, and the failures tell us exactly what to fix.

## What the baseline taught us

- **The one real miss is a trap.** For "register Sybase ASE with PMM" (retrieval-14), the answer ("PMM does not support ASE") is one row in a table. Longer sections that mention Sybase, PMM and "register" separately scored higher. Lexical search counts words and cannot tell that a sentence says "not supported".
- **Overview pages outrank specifics.** In retrieval-24, 25 and 27, `00-INDEX.md` (a summary page) ranked above the detailed document. That is why hit@5 looks fine at 96.9% while MRR is 0.885: the answer is in the top 5 but not always first.
- **Four questions have no answer in the corpus** (PXC "table is full", the PMM and New Relic PostgreSQL latency traps, and Oracle RAC). Search still returned 5 confident-looking results for each. M2 needs a relevance threshold so ASK AI can say "I found nothing".
- **A corpus gap is a finding in itself.** The latency facts are not written down anywhere in the manifest, so no retrieval method can find them. The fix there is documentation, not search.

## M1 status

M1 is complete and committed. The README note is in `ui/backend/ai/eval/`, and the full backend test suite passed before the commit. Next is M2, measured against this baseline: a relevance threshold so ASK AI can say it found nothing, smaller chunks so detail pages outrank summary pages, and semantic search for cases like the Sybase/PMM trap.
