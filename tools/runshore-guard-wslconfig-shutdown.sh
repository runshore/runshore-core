#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || true)"
if [[ -z "$ROOT" ]]; then
  echo "[FAIL] Run this from inside the RunShore repository."
  exit 1
fi
cd "$ROOT"

EXPECTED_BRANCH="work/containerd-runtime"
ACTUAL_BRANCH="$(git branch --show-current)"
if [[ "$ACTUAL_BRANCH" != "$EXPECTED_BRANCH" ]]; then
  echo "[FAIL] Expected branch $EXPECTED_BRANCH; found $ACTUAL_BRANCH."
  exit 1
fi

FILE="scripts/install/windows/prepare_windows_host.ps1"
if [[ ! -f "$FILE" ]]; then
  echo "[FAIL] Missing $FILE"
  exit 1
fi
if ! git ls-files --error-unmatch "$FILE" >/dev/null 2>&1; then
  echo "[FAIL] Expected $FILE to be tracked; refusing an unexpected target."
  exit 1
fi

TMP="$(mktemp "${TMPDIR:-/tmp}/runshore-wslconfig.XXXXXX")"
cleanup() { rm -f "$TMP"; }
trap cleanup EXIT

python3 - "$FILE" "$TMP" <<'PY'
from pathlib import Path
import sys, os, stat

src = Path(sys.argv[1])
dst = Path(sys.argv[2])
raw = src.read_bytes()
newline = b"\r\n" if b"\r\n" in raw else b"\n"
text = raw.decode("utf-8-sig")
text = text.replace("\r\n", "\n")
old = '''if (-not $changed) { Row PASS '.wslconfig' 'already set' }
elseif ($CheckOnly) { Row TODO '.wslconfig' 'would be updated as below'; $lines | ForEach-Object { "    $_" } }
else {
  if (Test-Path $f) { Cmd "Copy-Item $f $f.bak-$ts"; Copy-Item $f "$f.bak-$ts" }
  Cmd "write $f"; [IO.File]::WriteAllLines($f, $lines)
  Write-Host '  --- after ---'; Get-Content $f | ForEach-Object { "    $_" }
  Cmd 'wsl.exe --shutdown   (WSL reads .wslconfig when it starts)'; Wsl @('--shutdown') | Out-Null
  Row OK '.wslconfig' 'updated'
}'''
new = '''if (-not $changed) { Row PASS '.wslconfig' 'already set' }
elseif ($CheckOnly) { Row TODO '.wslconfig' 'would be updated as below'; $lines | ForEach-Object { "    $_" } }
elseif (-not (Ask 'Update the global .wslconfig now? This affects every WSL 2 distribution for this Windows user. Applying it will run wsl --shutdown and immediately stop ALL currently running WSL distributions. Save work in every WSL distro first.')) {
  Row WARN '.wslconfig' 'not changed; approval declined and no WSL shutdown was performed'
}
else {
  try {
    if (Test-Path $f) {
      $backup = "$f.bak-$ts"
      if (Test-Path -LiteralPath $backup) { throw "Refusing to overwrite existing backup: $backup" }
      Cmd "Copy-Item $f $backup"
      Copy-Item -LiteralPath $f -Destination $backup -ErrorAction Stop
    }
    Cmd "write $f"
    [IO.File]::WriteAllLines($f, $lines)
  } catch {
    Row FAIL '.wslconfig' "could not safely save the configuration: $($_.Exception.Message)"
    Finish 1
  }
  Write-Host '  --- after ---'; Get-Content $f | ForEach-Object { "    $_" }
  Cmd 'wsl.exe --shutdown   (stops every running WSL distribution for this user)'
  Wsl @('--shutdown') | Out-Null
  if ($LASTEXITCODE -ne 0) {
    Row FAIL '.wslconfig' "configuration was written, but wsl --shutdown failed (exit $LASTEXITCODE); backup retained if one existed"
    Finish 1
  }
  Row OK '.wslconfig' 'updated; all WSL distributions were shut down as explicitly approved'
}'''
if text.count(old) != 1:
    raise SystemExit("[FAIL] Could not find exactly one expected .wslconfig block; no change prepared.")
if "ALL currently running WSL distributions" in text:
    raise SystemExit("[FAIL] Approval warning appears to be already present; refusing duplicate patch.")
text = text.replace(old, new, 1)
if newline != b"\n":
    text = text.replace("\n", "\r\n")
dst.write_bytes(text.encode("utf-8"))
os.chmod(dst, stat.S_IMODE(src.stat().st_mode))
print("[OK] Prepared the explicit global WSL shutdown approval patch.")
print("[OK] .wslconfig scope and impact are stated in the approval prompt")
print("[OK] Declining approval leaves .wslconfig untouched and does not shut down WSL")
print("[OK] Backup collision and write errors stop before WSL shutdown")
print("[OK] WSL shutdown exit status is checked")
PY

echo
echo "Repository: $ROOT"
echo "Branch: $ACTUAL_BRANCH"
echo
echo "===== PROPOSED GLOBAL WSL CONFIGURATION SAFEGUARD ====="
diff -u -- "$FILE" "$TMP" || {
  rc=$?
  if [[ $rc -ne 1 ]]; then
    echo "[FAIL] diff failed with exit code $rc."
    exit "$rc"
  fi
}

echo
read -r -p "Apply explicit approval before global .wslconfig changes and WSL shutdown? Type y to approve: " APPROVE
if [[ "$APPROVE" != "y" ]]; then
  echo "[STOP] No repository file changed."
  exit 0
fi

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP_DIR="$HOME/RunShore-Safe-Backups/wslconfig-approval-$STAMP"
mkdir -p "$BACKUP_DIR"
cp -p -- "$FILE" "$BACKUP_DIR/$(basename "$FILE").before"
mv -- "$TMP" "$FILE"
trap - EXIT

echo
echo "[OK] Global WSL configuration approval safeguard applied."
echo "[OK] Backup: $BACKUP_DIR/$(basename "$FILE").before"
echo "[OK] No file was staged, committed or pushed."
echo
echo "Next: parse both Windows PowerShell scripts and inspect the .wslconfig diff."
git status --short -- "$FILE"
