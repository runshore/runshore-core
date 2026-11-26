KUBERNETES LOG EVIDENCE BOOK BUILDER

Purpose
-------
Creates a clean Word document from raw .log files under:
  docs/demos/story/kubernetes/01-* through 09-*

Ordering
--------
1. Numbered directories are processed in prefix order 01 through 09.
2. Within each directory, ordering is taken from `ls -1rt`.
3. Only regular *.log files are included; screenshots and other assets are excluded.
4. Raw source files are never changed.
5. ANSI terminal colour/control sequences are removed from the presentation copy for readability.

Use on macOS
------------
1. Copy build_kubernetes_log_book.py and build_kubernetes_log_book.sh to the repository root:
   platforrm-db-ob-release_v1/
2. Create a small virtual environment and install the one required package:
   python3 -m venv .venv
   source .venv/bin/activate
   python -m pip install python-docx
3. From the repository root, with the virtual environment active, run:
   ./build_kubernetes_log_book.sh
4. Output:
   Kubernetes_Log_Evidence_Book.docx

Optional PDF
------------
If LibreOffice is installed, run:
   ./build_kubernetes_log_book.sh --pdf
This creates both DOCX and PDF. If LibreOffice is not installed, open the DOCX in Microsoft Word and use Save As / Export to PDF.

Options
-------
Override source directory:
   ./build_kubernetes_log_book.sh --source-dir "docs/demos/story/kubernetes"

Override output path:
   ./build_kubernetes_log_book.sh --output "/path/to/Kubernetes_Log_Evidence_Book.docx"

If a required 01-09 directory is missing, the builder fails rather than silently generating an incomplete report. Only override this with --allow-missing-directories when an incomplete export is intentional.

Sharing warning
---------------
Review all logs for passwords, access tokens, secret values, customer data, account identifiers, and other material that should not be distributed before sharing the generated document outside the intended audience.
