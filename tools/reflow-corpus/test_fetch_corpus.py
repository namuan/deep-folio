"""Offline regression checks. Run with python3 -m unittest discover -s tools/reflow-corpus."""
import csv
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import fetch_corpus


class CorpusTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        path = Path(__file__).with_name("deep-folio-corpus.json")
        cls.manifest = json.loads(path.read_text(encoding="utf-8"))
        cls.docs = cls.manifest["documents"]

    def test_independent_documents(self):
        self.assertEqual(len(self.docs), 30)
        for field in ("id", "sha256", "download_url", "title"):
            self.assertEqual(len({d[field] for d in self.docs}), 30, field)
        for group in ("development", "holdout"):
            rows = [d for d in self.docs if d["split"] == group]
            fetch_corpus.validate(rows, group == "holdout")
            checks = [p for d in rows for p in d["checks"]]
            summary = self.manifest["summary"][group]
            self.assertEqual(len(checks), summary["labeled_pages"])
            self.assertEqual(sum(d["pages"] for d in rows), summary["pages"])
            self.assertEqual(sum(d["bytes"] for d in rows), summary["bytes"])
            features = {tag for p in checks for tag in p["features"]}
            self.assertTrue({"figure", "equation", "table", "complex-layout", "clean-prose",
                             "columns", "footnote", "scan", "broken-map"} <= features)
            for p in checks:
                self.assertIn(p["expected"], {"reflow", "inline", "original", "conditional"})
                self.assertTrue(p["ordered_landmarks"] and p["check"] and p["furniture"])
                if p["expected"] == "inline":
                    self.assertTrue(p["regions"])

    def test_split_selection_and_notes(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(fetch_corpus, "acquire") as acquire:
            for split, flags, prefix in (("development", [], "D"), ("holdout", ["--holdout"], "H")):
                acquire.reset_mock()
                with patch("sys.argv", ["fetch_corpus.py", "--out", tmp] + flags), patch("builtins.print"):
                    self.assertEqual(fetch_corpus.main(), 0)
                ids = {call.args[1]["id"] for call in acquire.call_args_list}
                self.assertEqual(ids, {d["id"] for d in self.docs if d["split"] == split})
                if not flags:
                    self.assertFalse((Path(tmp) / "holdout").exists())
                sheet = Path(tmp) / split / "review.csv"
                with sheet.open(encoding="utf-8-sig", newline="") as f:
                    rows = list(csv.DictReader(f))
                self.assertEqual({r["id"] for r in rows}, ids)
                self.assertTrue(all(r["id"].startswith(prefix) and not r["verdict"] for r in rows))
                sheet.write_text("review in progress", encoding="utf-8")
                fetch_corpus.review_sheet(sheet, [])
                self.assertEqual(sheet.read_text(encoding="utf-8"), "review in progress")

    def test_rejects_changed_bytes_without_replacing_file(self):
        with tempfile.TemporaryDirectory() as tmp, patch("subprocess.run") as download:
            path = Path(tmp) / "D01.pdf"
            data = b"%PDF-1.7\n"
            doc = dict(id="D01", bytes=len(data), sha256=hashlib.sha256(data).hexdigest())
            path.write_bytes(data)
            fetch_corpus.acquire(path.parent, doc, True)
            changed = data.replace(b"7", b"6")
            path.write_bytes(changed)
            with self.assertRaisesRegex(ValueError, "SHA-256"):
                fetch_corpus.acquire(path.parent, doc, False)
            download.assert_not_called()
            self.assertEqual(path.read_bytes(), changed)
