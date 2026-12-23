#!/usr/bin/env python3
"""Build and exercise a self-contained Ask AI runtime package with a fake LLM."""

from __future__ import annotations

import json
import os
import shutil
import socket
import subprocess
import tempfile
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
DOC_SOURCE = "docs/troubleshooting/2026-10-09/07-deploy-identity-check.md"
SCRIPT_SOURCE = "support/free_docker_space.sh"
TEST_API_KEY = "test-key-only-for-local-fake-provider"


class FakeAnthropic(BaseHTTPRequestHandler):
    request_count = 0
    evidence_checks: list[dict[str, bool]] = []

    def log_message(self, _format: str, *_args: object) -> None:
        return

    def do_POST(self) -> None:
        if self.path != "/v1/messages":
            self.send_error(404)
            return
        request = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))))
        type(self).request_count += 1
        if type(self).request_count % 2 == 1:
            user_message = next(m for m in request["messages"] if m["role"] == "user")
            question = str(user_message["content"])
            query = "DBPLAT_ALLOW_IDENTITY_MISMATCH one-run override" if "identity mismatch" in question else "podman image prune"
            response = {
                "id": "msg_fake_tool",
                "type": "message",
                "role": "assistant",
                "model": "fake-test-model",
                "content": [{"type": "tool_use", "id": "tool_search_1", "name": "search_runbooks", "input": {"query": query}}],
                "stop_reason": "tool_use",
                "usage": {"input_tokens": 1, "output_tokens": 1},
            }
        else:
            tool_blocks = [
                block
                for message in request["messages"]
                if isinstance(message.get("content"), list)
                for block in message["content"]
                if block.get("type") == "tool_result"
            ]
            tool_payload = json.loads(tool_blocks[-1]["content"]) if tool_blocks else {}
            results = tool_payload.get("data", {}).get("results", [])
            source = DOC_SOURCE if len(type(self).evidence_checks) == 0 else SCRIPT_SOURCE
            result = next((item for item in results if item.get("file") == source), {})
            has_reference = result.get("line_start", 0) > 0 and result.get("line_end", 0) >= result.get("line_start", 0)
            has_content = "dbplat_allow_identity_mismatch" in result.get("text", "").lower() if source == DOC_SOURCE else "podman image prune" in result.get("text", "").lower()
            type(self).evidence_checks.append({"reference": has_reference, "content": has_content})
            response = {
                "id": "msg_fake_answer",
                "type": "message",
                "role": "assistant",
                "model": "fake-test-model",
                "content": [{"type": "text", "text": "I found a relevant packaged reference; review its documented conditions before acting."}],
                "stop_reason": "end_turn",
                "usage": {"input_tokens": 1, "output_tokens": 1},
            }
        raw = json.dumps(response).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)


def free_port() -> int:
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return int(sock.getsockname()[1])


def wait_for_server(proc: subprocess.Popen[bytes], port: int) -> None:
    deadline = time.monotonic() + 20
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            raise RuntimeError("packaged backend exited before becoming ready")
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=0.2):
                return
        except OSError:
            time.sleep(0.1)
    raise RuntimeError("packaged backend did not become ready")


def post_question(port: int, question: str) -> dict:
    body = json.dumps({"message": question}).encode()
    request = urllib.request.Request(
        f"http://127.0.0.1:{port}/api/v1/ai/chat",
        data=body,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(request, timeout=15) as response:
        return json.loads(response.read())


def main() -> int:
    FakeAnthropic.request_count = 0
    FakeAnthropic.evidence_checks = []
    with tempfile.TemporaryDirectory(prefix="runshore-ai-package-") as scratch:
        scratch_path = Path(scratch)
        app = scratch_path / "installed-app"
        app.mkdir()
        bundle = app / "knowledge_bundle"
        subprocess.run(
            ["python3", str(ROOT / "scripts/release/build_knowledge_bundle.py"), "--root", str(ROOT), "--output", str(bundle)],
            check=True,
            cwd=ROOT,
            stdout=subprocess.DEVNULL,
        )
        binary = app / "database-assessment-platform"
        subprocess.run(
            ["go", "build", "-o", str(binary), "."],
            check=True,
            cwd=ROOT / "ui/backend",
            stdout=subprocess.DEVNULL,
        )
        # The installed app directory contains only the built service and the
        # generated corpus; its cwd has no docs/, patch_scripts/ or repository.
        if (app / "docs").exists() or (app / "patch_scripts").exists() or (app / ".git").exists():
            raise AssertionError("runtime fixture unexpectedly contains the development source tree")
        entries = json.loads((bundle / "BUNDLE-MANIFEST.json").read_text())["files"]
        forbidden = {"tools/check_mysql_db.sh", "tools/check_mysql_workload_activity.sh"}
        if forbidden.intersection(entries):
            raise AssertionError("held-back MySQL scripts entered the package")
        if any(Path(name).suffix.lower() in {".iso", ".dmg", ".pdf", ".zip", ".docx"} for name in entries):
            raise AssertionError("binary or unreviewed document entered the text bundle")

        fake = ThreadingHTTPServer(("127.0.0.1", 0), FakeAnthropic)
        fake_thread = threading.Thread(target=fake.serve_forever, daemon=True)
        fake_thread.start()
        backend_port = free_port()
        env = os.environ.copy()
        env.update(
            {
                "BACKEND_LISTEN": f"127.0.0.1:{backend_port}",
                "RUNSHORE_KNOWLEDGE_DIR": str(bundle),
                "DBPLAT_SETTINGS_DIR": str(app / "settings"),
                "ANTHROPIC_API_KEY": TEST_API_KEY,
                "ANTHROPIC_MODEL": "fake-test-model",
                "ANTHROPIC_BASE_URL": f"http://127.0.0.1:{fake.server_port}",
                "AI_WEB_SEARCH": "off",
            }
        )
        proc = subprocess.Popen([str(binary)], cwd=app, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            wait_for_server(proc, backend_port)
            doc_response = post_question(backend_port, "How do I override the deploy identity mismatch stop for one run?")
            script_response = post_question(backend_port, "My local Podman image store is running out of disk space.")
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(timeout=5)
            fake.shutdown()
            fake.server_close()
            fake_thread.join(timeout=2)

        if doc_response.get("web_search") != "off" or script_response.get("web_search") != "off":
            raise AssertionError("web search was not off in the packaged runtime test")
        tool_names = [call.get("tool") for response in (doc_response, script_response) for call in response.get("tool_calls", [])]
        if tool_names != ["search_runbooks", "search_runbooks"]:
            raise AssertionError("the runtime called an unexpected tool")
        if FakeAnthropic.request_count != 4 or any(not all(check.values()) for check in FakeAnthropic.evidence_checks):
            raise AssertionError(f"packaged references or line metadata did not reach the LLM request context: {FakeAnthropic.evidence_checks}")
        if not doc_response.get("reply") or not script_response.get("reply"):
            raise AssertionError("Ask AI did not return its fake-provider responses")

    print("PASS: isolated backend retrieved packaged troubleshooting guidance and script content with line references")
    print("PASS: both retrieved results reached the LLM request context; only search_runbooks was called")
    print("PASS: bundle excluded held-back scripts and binary/document archive formats")
    print("NOTE: fake provider validates runtime integration, not live model answer quality")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (AssertionError, OSError, RuntimeError, subprocess.CalledProcessError, urllib.error.URLError) as exc:
        print(f"FAIL: {exc}")
        raise SystemExit(1)
