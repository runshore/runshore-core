# Ask AI and LEARN

## Ask AI

Ask AI is a read-only assistant inside the console. It answers from live platform state and from a reviewed set of RunShore documents, and it never guesses about your infrastructure.

### What it can read

A closed set of read-only tools:

| Tool | What it reads |
|---|---|
| `get_connection_state` | Whether a database is deployed and how to connect |
| `get_observability_registration` | Whether a database is registered with PMM, New Relic or Splunk |
| `get_assessment_state` | The state of assessments |
| `get_workload_state` | Workload status |
| `get_replication_state` | Replication status |
| `get_resource_stats` | Resource figures |
| `list_evidence`, `read_evidence` | Stored evidence files from tests and assessments |
| `search_runbooks` | The reviewed document corpus |

It cannot run operations, change settings or reveal credentials. Optional web search is limited to an allowed list of sites, mostly the products' own documentation.

### How it answers

Every statement is labelled observed, unverified or inferred. Answers cite the file, heading and line range they used, and a weak-evidence rule makes it say when support is thin. It needs your own Anthropic API key, entered under ADMIN.

### The document corpus

Only files listed in `knowledge/manifest.txt` are searched. The list is an allowlist reviewed by a person, and a release check rejects files with credential patterns, developer-only commands, personal paths or private network addresses (`scripts/release/check_corpus_boundary.py`). A file held back is listed as a comment with the reason. To add a document: put it under `docs/`, add one line to the manifest, run the boundary check, and run the Go tests for `ui/backend/ai`.

### Keyword and meaning search

Keyword search is always on and sees new documents at once. Meaning search needs the optional embedding service (TEI) and the search index built from the manifest. With TEI on, search is hybrid (keyword plus meaning); with it off, keyword only. The Ask AI tab says which. See `docs/ask-ai-search.md` for turning TEI on and off.

If a document changes, the meaning index becomes stale until rebuilt. To rebuild it from a source checkout, start TEI (scale the `tei-embeddings` deployment in the `runshore-ai` namespace to 1, wait for rollout, forward port 18080), run `RAG_EMBED_URL=http://127.0.0.1:18080 bash scripts/release/build_rag_index.sh --root <repository folder>`, then scale TEI back to 0. The script builds the index, builds again (the second build must embed nothing and change nothing), and verifies it against the manifest; on any failure it removes the index and search falls back to keywords. The running backend reloads the index file when it changes, so no restart is needed. A release builds and verifies its own index from the staged corpus.

### Limits

Ask AI uses the Anthropic API only (a second provider is planned). Its notes about past results describe what was observed then, not live state; newer evidence wins.

## LEARN

Lessons with objectives, examples, links to the product owner's official documentation, a quiz and exercises that Ask AI marks. Marking notes stay on the server. A macOS, Linux or Compare switch changes the examples.

Seven areas are planned; only Operating systems is written (macOS, Linux, Bash, zsh, and macOS compared with Linux), plus a PostgreSQL secure-connections lesson. The format for writing lessons is in `learning/README.md`, and the areas are defined in `learning/curriculum/curriculum.yaml`. Subjects with no lesson files show as planned.
