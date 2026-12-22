#!/usr/bin/env python3
"""Tests for check_corpus_boundary.py. Run: python3 scripts/release/test_check_corpus_boundary.py"""

from __future__ import annotations

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

CHECK = Path(__file__).resolve().parent / "check_corpus_boundary.py"


def make_root(files: dict, manifest: str) -> Path:
    root = Path(tempfile.mkdtemp())
    (root / "knowledge").mkdir()
    (root / "knowledge" / "manifest.txt").write_text(manifest, encoding="utf-8")
    for rel, text in files.items():
        path = root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
    return root


def run(root: Path, *extra: str):
    p = subprocess.run([sys.executable, str(CHECK), "--root", str(root), *extra],
                       capture_output=True, text=True)
    return p.returncode, p.stdout


class CorpusBoundary(unittest.TestCase):
    def test_clean_corpus_passes(self):
        root = make_root({"docs/a.md": "Use the Connect button.\n"}, "docs/a.md\n")
        code, out = run(root)
        self.assertEqual(code, 0)
        self.assertIn("[OK]", out)

    def test_placeholders_are_not_private_paths(self):
        text = "see /Users/you/.zshrc and C:\\Users\\<win-user>\\.wslconfig and /home/$USER/x\n"
        root = make_root({"docs/a.md": text}, "docs/a.md\n")
        self.assertEqual(run(root)[1].count("private path"), 0)

    def test_real_names_dev_commands_and_lan_addresses_are_found(self):
        text = "cd /Users/alice/repo\nrun docker exec db sh\nhost 192.168.5.15\nuse minikube\n"
        root = make_root({"docs/a.md": text}, "docs/a.md\n")
        code, out = run(root)
        self.assertEqual(code, 0, "warn only without a review file")
        for rule in ("private path", "dev command", "LAN address"):
            self.assertIn(rule, out)
        self.assertIn("[WARN]", out)

    def test_held_sources_are_not_scanned(self):
        root = make_root({"docs/held.md": "docker run x\n"}, "# HELD (dev command x1): docs/held.md\n")
        code, out = run(root)
        self.assertEqual(code, 0)
        self.assertIn("[OK]", out)

    def test_accepted_hits_pass_and_new_hits_fail(self):
        root = make_root({"docs/a.md": "run docker run x\n"}, "docs/a.md\n")
        self.assertEqual(run(root, "--accept")[0], 0)
        self.assertEqual(run(root)[0], 0)
        (root / "docs/a.md").write_text("line changed: docker run y\n", encoding="utf-8")
        self.assertEqual(run(root)[0], 0, "editing an accepted line is not a new hit")
        (root / "docs/a.md").write_text("docker run y\ndocker exec z\n", encoding="utf-8")
        code, out = run(root)
        self.assertEqual(code, 1)
        self.assertIn("1 new", out)
        (root / "docs/b.md").write_text("ssh /home/bob/key\n", encoding="utf-8")
        (root / "knowledge/manifest.txt").write_text("docs/a.md\ndocs/b.md\n", encoding="utf-8")
        (root / "docs/a.md").write_text("docker run y\n", encoding="utf-8")
        self.assertEqual(run(root)[0], 1, "a new file with a hit fails")

    def test_missing_manifest_is_an_error(self):
        code, _ = run(Path(tempfile.mkdtemp()))
        self.assertEqual(code, 2)


if __name__ == "__main__":
    unittest.main()
