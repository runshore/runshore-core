#!/usr/bin/env bash
# Resource groups that are never deleted and never count as "left behind":
# Azure creates NetworkWatcherRG / DefaultResourceGroup-* / cloud-shell-storage-*
# itself (free or near-free); a Terraform state resource group must survive;
# anything tagged keep=true is kept on purpose.
azure_exempt_groups() {
    local root="$1"
    printf '%s\n' 'NetworkWatcherRG' 'DefaultResourceGroup-.*' 'cloud-shell-storage-.*'
    python3 - "${root}/platform" <<'PYB'
import json, os, re, sys
out = set()
for r, dirs, files in os.walk(sys.argv[1]):
    for f in files:
        p = os.path.join(r, f)
        if f == "terraform.tfstate" and os.path.basename(r) == ".terraform":
            try:
                be = json.load(open(p)).get("backend") or {}
                if be.get("type") == "azurerm" and (be.get("config") or {}).get("resource_group_name"):
                    out.add(re.escape(be["config"]["resource_group_name"]))
            except Exception:
                pass
        elif f.endswith(".tf") and "/.terraform" not in r:
            try:
                for blk in re.findall(r'backend\s+"azurerm"\s*\{([^}]*)\}', open(p, errors="ignore").read()):
                    out.update(re.escape(x) for x in re.findall(r'resource_group_name\s*=\s*"([^"$]+)"', blk))
            except Exception:
                pass
print("\n".join(sorted(out)))
PYB
    az group list --query "[?tags.keep=='true'].name" -o tsv 2>/dev/null | sed 's/[][\.*^$+?(){}|]/\\&/g'
}
