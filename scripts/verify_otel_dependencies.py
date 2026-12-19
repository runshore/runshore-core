#!/usr/bin/env python3
import json
import subprocess
import sys

def run_cmd(cmd):
    res = subprocess.run(cmd, shell=True, capture_output=True, text=True)
    return res

def main():
    print("======================================================================")
    print("🔍 CORE DEPENDENCY AUDIT: KUBERNETES SECRETS & ENDPOINTS")
    print("======================================================================")

    # 1. Inspect the mirror secret in the sybase namespace
    print("\n[CHECK 1] Inspecting 'newrelic-license-mirror' in namespace [sybase]...")
    res_mirror = run_cmd("kubectl get secret newrelic-license-mirror -n sybase -o json")
    
    if res_mirror.returncode == 0:
        try:
            mirror_json = json.loads(res_mirror.stdout)
            keys = list(mirror_json.get("data", {}).keys())
            print(f"  ✅ Secret found. Available keys: {keys}")
        except Exception as e:
            print(f"  ❌ Error parsing secret JSON: {e}")
    else:
        print(f"  ❌ Secret 'newrelic-license-mirror' NOT FOUND in sybase namespace.")
        print(f"     Reason: {res_mirror.stderr.strip()}")

    # 2. Audit the actual reference secret in the newrelic namespace for comparison
    print("\n[CHECK 2] Inspecting source 'newrelic-license' in namespace [newrelic]...")
    res_source = run_cmd("kubectl get secret newrelic-license -n newrelic -o json")
    if res_source.returncode == 0:
        try:
            source_json = json.loads(res_source.stdout)
            keys = list(source_json.get("data", {}).keys())
            print(f"  ✅ Source secret found. Available keys: {keys}")
        except Exception as e:
            print(f"  ❌ Error parsing source JSON: {e}")
    else:
        print(f"  ❌ Source secret 'newrelic-license' not found in newrelic namespace.")

    # 3. Discover exact internal endpoints matching cluster.local in the splunk namespace
    print("\n[CHECK 3] Discovering active internal routes in namespace [splunk]...")
    res_svc = run_cmd("kubectl get svc -n splunk -o json")
    
    if res_svc.returncode == 0:
        try:
            svc_json = json.loads(res_svc.stdout)
            items = svc_json.get("items", [])
            print(f"  Found {len(items)} service endpoints:")
            for svc in items:
                name = svc.get("metadata", {}).get("name", "")
                ports = [f"{p.get('port')}/{p.get('protocol')}" for p in svc.get("spec", {}).get("ports", [])]
                cluster_ip = svc.get("spec", {}).get("clusterIP", "")
                print(f"  🔹 Service: {name:<35} | IP: {cluster_ip:<15} | Ports: {ports}")
        except Exception as e:
            print(f"  ❌ Error parsing service endpoints: {e}")
    else:
        print(f"  ❌ Failed to query services in splunk namespace: {res_svc.stderr.strip()}")
        
    print("\n======================================================================")

if __name__ == "__main__":
    main()

