#!/usr/bin/env python3
import json
import subprocess
import time
import os
import base64

def patch_secret():
    secret_name = "newrelic-sybase-nridb-env"
    namespace = "newrelic"
    backup_dir = "./runtime/state"
    
    print(f"🔄 Fetching current cluster data state for secret: {secret_name}")
    try:
        cmd_get = ["kubectl", "get", "secret", secret_name, "-n", namespace, "-o", "json"]
        result = subprocess.run(cmd_get, capture_output=True, text=True, check=True)
        secret_data = json.loads(result.stdout)
    except subprocess.CalledProcessError as e:
        print(f"❌ Error extracting target cluster secret resources: {e.stderr}")
        return

    # 1. Assert target environment conditions
    if "data" not in secret_data:
        secret_data["data"] = {}
        
    # 2. Check for duplicate configurations to prevent dirty overwrites
    target_key = "NEW_RELIC_HOST"
    target_value_raw = "insights-collector.eu01.nr-data.net"
    target_value_b64 = base64.b64encode(target_value_raw.encode('utf-8')).decode('utf-8')
    
    if secret_data["data"].get(target_key) == target_value_b64:
        print("🛡️ Validation Guard: Correct EU region host string is already present. No edits required.")
        return

    # 3. Create a timestamped architectural tracking backup
    os.makedirs(backup_dir, exist_ok=True)
    timestamp = time.strftime("%Y%m%d-%H%M%S")
    backup_path = os.path.join(backup_dir, f"{secret_name}-backup-{timestamp}.json")
    
    with open(backup_path, 'w', encoding='utf-8') as f:
        json.dump(secret_data, f, indent=2)
    print(f"💾 Secure backup successfully recorded at path: {backup_path}")

    # 4. Inject the precise target endpoint configuration
    secret_data["data"][target_key] = target_value_b64
    
    # Clean up mutable metadata parameters to prevent deployment validation conflicts
    if "metadata" in secret_data:
        secret_data["metadata"].pop("resourceVersion", None)
        secret_data["metadata"].pop("uid", None)
        secret_data["metadata"].pop("creationTimestamp", None)
        if "annotations" in secret_data["metadata"]:
            secret_data["metadata"]["annotations"].pop("kubectl.kubernetes.io/last-applied-configuration", None)

    # 5. Apply the modified secret back to the local cluster cluster scope
    try:
        proc = subprocess.Popen(["kubectl", "apply", "-f", "-"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        stdout, stderr = proc.communicate(input=json.dumps(secret_data))
        if proc.returncode != 0:
            raise Exception(stderr)
        print("✅ Secret parameter modification applied successfully to Kubernetes resources.")
    except Exception as ex:
        print(f"❌ Secret sync transaction failed: {ex}")
        return

    # 6. Trigger rolling deployment restart sequence to update the running container contexts
    print("🔄 Restarting container deployment loop to register active environment changes...")
    subprocess.run(["kubectl", "rollout", "restart", "deployment/newrelic-sybase-nridb", "-n", namespace], check=True)
    print("🚀 Deployment rolling restart transaction pushed cleanly.")

if __name__ == "__main__":
    patch_secret()

