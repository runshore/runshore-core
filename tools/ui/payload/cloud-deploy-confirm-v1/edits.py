#!/usr/bin/env python3
"""cloud-deploy-confirm-v1: typed confirmation (AWS / AZURE / GCP) before any Deploy on a cloud scope.
Usage: python3 edits.py <repo-root>. Each edit: skipped if applied, applied only if its anchor occurs once, else FAIL."""
import sys
from pathlib import Path
root = Path(sys.argv[1]); out = []

def edit(rel, marker, old, new):
    p = root / rel; t = p.read_text()
    if marker in t:
        out.append(f"  SKIP  {rel}: already applied"); return
    n = t.count(old)
    if n != 1:
        print(f"  FAIL  {rel}: anchor found {n} times:\n{old}"); sys.exit(1)
    p.write_text(t.replace(old, new)); out.append(f"  OK    {rel}")

A = "ui/frontend/src/App.jsx"; U = "ui/frontend/src/hooks/usePipeline.js"

# 1. Platform Deploy (Platform bar and the deploy-first gate both call handleEnvironmentAction)
edit(A, "runshore-cloud-deploy-confirm-v1",
     '    if (action === "destroy") {\n      const confirmed = window.confirm(',
     '    // runshore-cloud-deploy-confirm-v1: type the cloud\'s name before deploying on AWS, Azure or GCP\n'
     '    if (action === "deploy" && !confirmCloudDeploy(domainScope, "Deploy the platform")) {\n      return;\n    }\n\n'
     '    if (action === "destroy") {\n      const confirmed = window.confirm(')
edit(A, 'import { confirmCloudDeploy } from "./components/shared/cloudDeployConfirm";',
     'export default function App() {',
     'import { confirmCloudDeploy } from "./components/shared/cloudDeployConfirm"; // runshore-cloud-deploy-confirm-v1\n\nexport default function App() {')

# 2. Database and observability Deploy (the confirmation window's Confirm Action button)
edit(U, "runshore-cloud-deploy-confirm-v1",
     '    const {\n      type,\n      name: targetName,\n      action: targetAction,\n    } = pendingTask;\n',
     '    const {\n      type,\n      name: targetName,\n      action: targetAction,\n    } = pendingTask;\n\n'
     '    // runshore-cloud-deploy-confirm-v1: on AWS, Azure or GCP, type the cloud\'s name first; the window stays open if not\n'
     '    if (String(targetAction).toUpperCase() === "DEPLOY" &&\n'
     '        !confirmCloudDeploy(domainScope, `Deploy ${targetName}`)) {\n      return;\n    }\n')
edit(U, 'import { confirmCloudDeploy } from "../components/shared/cloudDeployConfirm";',
     'import usePlatform from "./usePlatform";\n',
     'import usePlatform from "./usePlatform";\nimport { confirmCloudDeploy } from "../components/shared/cloudDeployConfirm"; // runshore-cloud-deploy-confirm-v1\n')

print("\n".join(out)); print("EDITS=OK")
