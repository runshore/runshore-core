#!/usr/bin/env python3

from pathlib import Path
from datetime import datetime
import subprocess
import re
import os

ROOT = Path.cwd()
STAMP = datetime.now().strftime("%Y%m%d-%H%M%S")
REPORT = Path("/tmp") / f"runshore-engineering-architecture-{STAMP}.md"

EXCLUDED = {
    ".git", ".runshore-backups", "node_modules", "vendor",
    "dist", "build", "target", "__pycache__", ".venv",
    "venv", "coverage", ".terraform"
}

TEXT_SUFFIXES = {
    ".sh", ".py", ".go", ".js", ".jsx", ".ts", ".tsx",
    ".yaml", ".yml", ".json", ".toml", ".md", ".sql",
    ".tf", ".hcl", ".env.example", ".properties",
    ".xml", ".conf", ".service"
}

SECRET_LINE = re.compile(
    r'(password|passwd|secret|api[_-]?key|token)\s*[:=]\s*["\'][^"\']+',
    re.I
)

PATTERNS = {
    "Database Engineering": re.compile(
        r'backup|restore|pitr|point.in.time|transaction.?log|'
        r'failover|replication|validation|integrity|recovery|'
        r'cloudnativepg|perconaxtradb|perconaservermongodb|'
        r'customer_orders|load database|load transaction',
        re.I
    ),
    "Platform Engineering": re.compile(
        r'kubernetes|kubectl|containerd|k3s|helm|statefulset|'
        r'namespace|deployment|orchestrator|platform_runtime',
        re.I
    ),
    "Infrastructure Automation": re.compile(
        r'terraform|provider|eks|aks|gke|cloud.?init|'
                                                      ,
        re.I
    ),
    "Observability Engineering": re.compile(
        r'prometheus|grafana|pmm|new.?relic|splunk|cloudwatch|'
        r'metrics|telemetry|collector|dashboard|alert|registration',
        re.I
    ),
    "AI Engineering": re.compile(
        r'ai-agent|anthropic|openai|tool.?call|read.only|'
        r'allowlist|evidence|runbook|redact|chat|approval',
        re.I
    ),
    "Reliability Engineering": re.compile(
        r'health|readiness|liveness|retry|timeout|rollback|'
        r'recovery|resilien|idempot|failure|error|validation',
        re.I
    ),
    "Knowledge Engineering": re.compile(
        r'runbook|knowledge|documentation|assessment.schema|'
        r'contract|evidence|learning|guide|procedure',
        re.I
    ),
    "Application Engineering": re.compile(
        r'react|vite|gin|express|django|spring|wordpress|'
        r'idurar|frontend|backend|api|route|component',
        re.I
    )
}

DBS = ["mongodb", "mysql", "postgres", "sybase"]

def excluded(path):
    return any(part in EXCLUDED for part in path.parts)

def files_under(path):
    base = ROOT / path
    if not base.exists():
        return []
    return sorted(
        p for p in base.rglob("*")
        if p.is_file()
        and not excluded(p.relative_to(ROOT))
        and p.stat().st_size < 2_000_000
    )

def relative(path):
    try:
        return str(path.relative_to(ROOT))
    except ValueError:
        return str(path)

def git(command):
    try:
        result = subprocess.run(
            ["git"] + command,
            cwd=ROOT,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            timeout=15
        )
        return result.stdout.strip() or "(no output)"
    except Exception as exc:
        return f"Unavailable: {exc}"

lines = []

def add(value=""):
    lines.append(str(value))

def heading(value):
    add()
    add(f"## {value}")
    add()

def inventory(title, paths, limit=250):
    heading(title)
    found = []
    for path in paths:
        found.extend(files_under(path))

    found = sorted(set(found))
    add(f"Files found: **{len(found)}**")
    for path in found[:limit]:
        add(f"- `{relative(path)}`")
    if len(found) > limit:
        add(f"- ... {len(found) - limit} additional files omitted")
    if not found:
        add("(No matching files found.)")
    return found

def source_evidence(title, paths, pattern, max_files=12, max_matches=18):
    heading(title)
    candidates = []
    for path in paths:
        candidates.extend(files_under(path))

    matched_files = 0
    for path in sorted(set(candidates)):
        if path.suffix.lower() not in TEXT_SUFFIXES:
            continue
        try:
            content = path.read_text(errors="replace").splitlines()
        except Exception:
            continue

        matches = []
        for number, line in enumerate(content, 1):
            if pattern.search(line) and not SECRET_LINE.search(line):
                cleaned = line.strip()
                if cleaned:
                    matches.append((number, cleaned[:240]))

        if not matches:
            continue

        matched_files += 1
        add(f"### `{relative(path)}`")
        for number, text in matches[:max_matches]:
            add(f"- L{number}: `{text}`")
        if len(matches) > max_matches:
            add(f"- ... {len(matches) - max_matches} more matching lines")
        if matched_files >= max_files:
            add("- Further matching files omitted.")
            break

    if not matched_files:
        add("(No matching source lines found.)")

def section_summary(name, paths):
    heading(name)
    found = []
    for path in paths:
        found.extend(files_under(path))
    found = sorted(set(found))
    add(f"Files found: **{len(found)}**")
    for path in found[:100]:
        add(f"- `{relative(path)}`")
    if len(found) > 100:
        add(f"- ... {len(found) - 100} additional files omitted")
    if not found:
        add("(No matching files found.)")

add("# RunShore V2 — Engineering Architecture Evidence Report")
add()
add(f"- Generated: {datetime.now().isoformat(timespec='seconds')}")
add(f"- Repository: `{ROOT}`")
add("- Method: read-only filesystem and source inspection")
add("- This report inventories source evidence; it does not prove runtime success.")
add()

heading("1. Repository and Git state")
add(f"- Branch: `{git(['branch', '--show-current'])}`")
add(f"- Commit: `{git(['rev-parse', '--short', 'HEAD'])}`")
add()
add("### Working tree")
add("```text")
add(git(["status", "--short"]))
add("```")
add()
add("### Top-level directories")
for path in sorted(ROOT.iterdir()):
    if path.is_dir() and path.name not in EXCLUDED:
        add(f"- `{path.name}/`")

# Application engineering
section_summary(
    "2. Application Engineering",
    ["ui/frontend", "ui/backend", "apps", "common"]
)
source_evidence(
    "Application source evidence",
    ["ui/frontend", "ui/backend"],
    PATTERNS["Application Engineering"]
)

# Database engineering
for db in DBS:
    dbroot = f"db-platform/{db}"
    inventory(
        f"3. Database Engineering — {db.upper()} script inventory",
        [dbroot],
        180
    )
    source_evidence(
        f"{db.upper()} — recovery, restore and validation source evidence",
        [dbroot],
        PATTERNS["Database Engineering"],
        max_files=18,
        max_matches=22
    )

inventory(
    "Database Engineering — shared assessment framework",
    ["db-platform/common"],
    200
)
source_evidence(
    "Shared assessment execution framework",
    ["db-platform/common"],
    re.compile(
        r'phase|assessment|evidence|execute|status|success|'
        r'platform|validation|artifact',
        re.I
    ),
    max_files=15
)

# Platform engineering
inventory(
    "4. Platform Engineering — Kubernetes and runtime assets",
    ["platform", "argocd", "setup"],
    250
)
source_evidence(
    "Platform orchestration and runtime source evidence",
    ["ui/backend/platform", "platform"],
    PATTERNS["Platform Engineering"],
    max_files=20
)

# Infrastructure automation
inventory(
    "5. Infrastructure Automation — Terraform and cloud deployment",
    ["platform/cloud", "platform"],
    250
)
source_evidence(
    "Cloud provider and infrastructure execution evidence",
    ["ui/backend/platform", "platform/cloud"],
    PATTERNS["Infrastructure Automation"],
    max_files=20
)

# Observability
inventory(
    "6. Observability Engineering",
    ["observability"],
    250
)
source_evidence(
    "Observability implementation evidence",
    ["observability", "ui/backend"],
    PATTERNS["Observability Engineering"],
    max_files=20
)

# AI
inventory(
    "7. AI Engineering",
    ["ai", "ai-agent-readonly-suite", "ui/backend/ai"],
    200
)
source_evidence(
    "AI controls, tools and evidence boundaries",
    ["ai", "ai-agent-readonly-suite", "ui/backend/ai"],
    PATTERNS["AI Engineering"],
    max_files=20
)

# Reliability
inventory(
    "8. Reliability Engineering — scripts, tests and health checks",
    ["scripts", "tools", "ui/backend"],
    250
)
source_evidence(
    "Reliability and operational safety evidence",
    ["scripts", "tools", "ui/backend"],
    PATTERNS["Reliability Engineering"],
    max_files=20
)

# Knowledge
inventory(
    "9. Knowledge Engineering — documentation and contracts",
    ["knowledge", "docs", "learning", "support", "db-platform/common"],
    250
)
source_evidence(
    "Knowledge, runbook and contract evidence",
    ["knowledge", "docs", "learning", "db-platform/common"],
    PATTERNS["Knowledge Engineering"],
    max_files=18
)

# Tests
heading("10. Test inventory")
test_files = []
for path in ["ui", "db-platform", "platform", "observability", "scripts"]:
    for file in files_under(path):
        name = file.name.lower()
        if (
            name.endswith("_test.go")
            or name.startswith("test_")
            or ".test." in name
            or ".spec." in name
            or "tests" in file.parts
        ):
            test_files.append(file)

test_files = sorted(set(test_files))
add(f"Test-related files found: **{len(test_files)}**")
for path in test_files[:250]:
    add(f"- `{relative(path)}`")
if len(test_files) > 250:
    add(f"- ... {len(test_files) - 250} additional test files omitted")

# Customer applications
inventory(
    "11. Customer workloads — distinguish from RunShore platform code",
    ["apps"],
    250
)

# Configuration and architecture documents
inventory(
    "12. Existing architecture, ADR and project documentation",
    ["docs", "knowledge", "learning"],
    250
)

# Static consistency checks
heading("13. Static architecture checks")
checks = [
    ("Shared assessment schema",
     ROOT / "db-platform/common/contracts/assessment.schema.yaml"),
    ("Shared assessment runner",
     ROOT / "db-platform/common/execution/assessment_runner.sh"),
    ("Shared phase runner",
     ROOT / "db-platform/common/execution/phase_runner.sh"),
    ("Shared evidence collector",
     ROOT / "db-platform/common/execution/evidence_collector.sh"),
    ("Backend entry point",
     ROOT / "ui/backend/main.go"),
    ("Frontend package manifest",
     ROOT / "ui/frontend/package.json"),
    ("AI route implementation",
     ROOT / "ui/backend/ai/routes.go"),
    ("Runtime cleanup script",
     ROOT / "scripts/runtime/stop_inflight.sh"),
    ("Sybase PITR orchestrator",
     ROOT / "db-platform/sybase/assessment/kubernetes/run_assessment.sh"),
    ("Sybase PITR workload",
     ROOT / "db-platform/sybase/assessment/kubernetes/pitr_workload.sh"),
    ("Sybase PITR recovery",
     ROOT / "db-platform/sybase/assessment/kubernetes/pitr_recovery.sh"),
]

for label, path in checks:
    status = "PRESENT" if path.exists() else "MISSING"
    add(f"- {label}: **{status}** — `{relative(path)}`")

heading("14. Interpretation and limitations")
add(
    "- File presence proves that an asset exists, not that it works."
)
add(
    "- Source matches are evidence for manual review, not proof of execution."
)
add(
    "- No deployment, database operation, Kubernetes mutation or test suite "
    "was run by this script."
)
add(
    "- Runtime capability must be supported separately by test results, "
    "execution logs and observed system state."
)
add(
    "- Third-party customer applications are inventoried separately from "
    "RunShore-owned platform code."
)
add(
    "- Generated runtime data, Git metadata, dependency directories and "
    "repository backup directories are excluded."
)

REPORT.write_text("\n".join(lines) + "\n")

print()
print("============================================================")
print(" RUNSHORE ENGINEERING ARCHITECTURE COLLATION COMPLETE")
print("============================================================")
print(f"Repository : {ROOT}")
print(f"Report     : {REPORT}")
print(f"Size       : {REPORT.stat().st_size:,} bytes")
print()
print("No application files were modified.")
print("No deployments or database operations were executed.")
print()
print("Next: inspect the generated report.")
