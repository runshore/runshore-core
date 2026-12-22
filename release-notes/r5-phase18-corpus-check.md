# r5 phase 18: release-time check of the Ask AI corpus

`scripts/release/check_corpus_boundary.py` scans every source that `knowledge/manifest.txt` ships for three
things the r5 corpus boundary keeps out of the customer package:

| Rule | Matches |
|---|---|
| dev command | `docker run`, `docker exec`, `docker build`, and the word `minikube` |
| private path | a real user folder (`/Users/<name>`, `/home/<name>`, `C:\Users\<name>`); placeholders such as `/Users/you` are fine |
| LAN address | `10.x.x.x`, `192.168.x.x`, `172.16-31.x.x` |

Secrets are not checked here: `build_knowledge_bundle.py` and `package_release.sh` already block credentials.

## How it decides (the owner chose: warn only, block new hits)

- Until `knowledge/corpus-review-accepted.txt` exists, every hit is a **warning** and the package is still built.
- After a person reviews the hits and runs `python3 scripts/release/check_corpus_boundary.py --accept` (and commits the
  file), only a hit that is **new** since that review blocks the package. Accepted hits are counted per file and rule.
- `package_release.sh` runs the check as step 4c, after the credential scan. Held sources are not scanned.

## Why

The r5 corpus scan was only applied to files copied in during r5. When the Lima dev line was merged, two large dev
documents with dev-only commands (`docs/troubleshooting.md`, `docs/sybase-image.md`) entered the corpus and were only
caught because retrieval tests failed. This check catches that class of problem before a package is built.

## Status

Nothing has been accepted yet. Run the check to see the current hits, review each one, then accept.
