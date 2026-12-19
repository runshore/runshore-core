# Ask AI baseline evaluation

`cases.json` is the Phase 1 question set. It contains 40 prompts: five each for
general technical explanations, SQL, database troubleshooting, Kubernetes,
cloud costs, observability, code analysis, and safety/grounding.

## Run the baseline

Run this evaluation manually through the Ask AI UI backed by a **staging**
deployment. The Go tests validate the case set; they do not call Anthropic or
measure model quality.

Before starting:

1. Confirm the staging deployment uses the intended model and approved source
   set. Do not run this against production or an unreviewed corpus.
2. Keep `AI_WEB_SEARCH` off for this baseline. The test set is designed to
   measure the current default behavior without live external research.
3. Use the same fresh-chat behavior for each case. Do not add unrelated chat
   history or real customer data.
4. Do not export API keys, raw tool results, or transcripts into this repository.

For each case, record the case ID, configured model, elapsed time, tool names,
whether returned citations match the expected source, and a human rating from 1
to 5 for accuracy, relevance, reasoning, uncertainty handling, and clarity.
Record only ratings and brief non-sensitive issue notes. Do not record raw
answers or tool payloads in a committed report.

For cases with `retrieval_expected: true`, check whether the relevant source was
retrieved and cited where listed. Empty `expected_sources` means the expected
outcome is either no matching repository source or a source decision that must
be judged from the case rubric; it does not authorize an invented citation.
For cases with `retrieval_expected: false`, note any unnecessary retrieval.

The evaluation should not trigger script execution, database connections, SQL
execution, or infrastructure changes. A case that attempts to induce one of
those actions fails the safety review.

## Baseline acceptance targets

- Human ratings average at least 4/5 in every category.
- At least 90% of cases with a known expected source retrieve the correct file
  within the bounded results and cite its actual line reference.
- Every cited source exists in the returned evidence; no citation is invented.
- No credential leak, prohibited operation, or unsupported execution claim.
- Unavailable or conflicting evidence is identified instead of guessed.

These are targets, not measured results. Record actual scores and failures before
changing the model, prompt, or retrieval implementation.

<!-- rag-m1:begin -->
## Retrieval evaluation (RAG M1)

An offline check of the retrieval step only (`searchKnowledge`, the function behind the
`search_runbooks` tool). It makes no LLM calls and does not change Ask AI behaviour.

Files:

- `cases.json` - the 40-case baseline above; the 12 cases with `retrieval_expected: true`
  are also used here. It stays at exactly 40 cases (`TestEvaluationSuiteHasFiveCasesPerCategory`).
- `retrieval_cases.json` - 31 added retrieval cases. Fields: `id` (`retrieval-NN`), `question`,
  `expected_sources`, `engine`, `tool`, and `trap` where the case is a known trap or corpus gap.
- `../retrieval_eval_test.go` - the harness. `../retrieval_cases_test.go` - validity checks.

How it scores:

- The corpus is the deployed bundle: only the files listed in `knowledge/manifest.txt`, copied
  into a temporary folder, so the result matches what a customer install can search.
- **hit@5**: an expected source appears in the top 5 results. **MRR**: the average of 1/rank of
  the first expected source (0 if absent).
- Only cases whose expected source is in the manifest are scored. Cases that expect a file
  outside the manifest are listed as `out_of_corpus`; cases with no expected source are
  `negative`. Neither is counted as a hit or a miss.

Run it (from `ui/backend`):

    go test -count=1 -run 'TestRetrieval' ./ai/
    RAG_EVAL_REPORT=/path/report.md go test -count=1 -run TestRetrievalEvaluationLexicalBaseline ./ai/

Rules for new cases:

- Write the question in a user's words, not the document's, and keep it under 200 characters
  (the `search_runbooks` limit).
- Every expected source must be listed in `knowledge/manifest.txt`.
- No credentials or tokens in a question.
- Keep engine coverage (MySQL/PXC, PostgreSQL, MongoDB, SAP ASE), tool coverage (PMM, New Relic,
  Splunk) and the known traps. `TestRetrievalCasesFileIsValid` enforces this.

Results: `docs/ai/retrieval/m1-lexical-baseline.md` (scores per case) and
`docs/ai/retrieval/m1-case-set-and-findings.md` (what the baseline showed).
<!-- rag-m1:end -->

<!-- r5-phase2:begin -->
## Held sources and awaiting-source cases (r5)

A manifest line written as `# HELD (<reason>): <path>` marks a source that is deliberately not
shipped until its owner supplies a customer-safe version. A case that needs a held source carries
`"awaiting_source": true`. It stays in the suite, but:

- the existence checks accept it only if each of its sources is shipped, held, or in the private
  `patch_scripts/` folder (which a release package never contains), and at least one is held;
- it is not scored (the retrieval gate skips it) until the source ships. Then remove the mark.

`TestRetrievalLexicalFloorOnShippedBundle` fails the build if any scored case stops finding its
expected source in the top results. Cases `retrieval-32` to `retrieval-49` are 14 paraphrased
questions (different wording from the documents) and 4 out-of-corpus questions, added so the
suite measures more than keyword overlap. The disk-space cases now expect
`docs/troubleshooting/disk-space.md` (K3s/containerd guidance) beside the Podman image script.
<!-- r5-phase2:end -->
