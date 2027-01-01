#!/usr/bin/env python3
"""Prepare Deep Folio's public, noncommercial Reflow fixtures using Python 3.9+ and curl.

Save next to deep-folio-corpus.json. Run outside the app and use a fresh test library.
  python3 fetch_corpus.py                  # download development PDFs and blank review CSV
  python3 fetch_corpus.py --verify-only    # offline integrity check
  python3 fetch_corpus.py --holdout        # evaluation only, after freezing the build
  python3 fetch_corpus.py --holdout --verify-only

Run with --out PATH to change the local destination. No PDF, result or trace is uploaded.
Only the chosen split's labels are exported. Keep the master JSON with the evaluator.
Files are named by ID. Mismatches are refused. Never silently re-pin a changed PDF.
Review each record's rights before use. Preserve credits and third-party notices.
"""
import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from urllib.parse import urlsplit


def validate(rows, holdout):
    prefix, count = ("H", 10) if holdout else ("D", 20)
    if (sorted(d["id"] for d in rows) != [f"{prefix}{i:02}" for i in range(1, count + 1)]
            or len({d["sha256"] for d in rows}) != count):
        raise ValueError("Invalid document IDs, count or duplicate hashes")
    for d in rows:
        pages = [p["page"] for p in d["checks"]]
        if (urlsplit(d["download_url"]).scheme != "https"
                or not re.fullmatch("[0-9a-f]{64}", d["sha256"])
                or d["bytes"] < 5 or not d["rights"]["evidence"]
                or not pages or pages != sorted(set(pages))
                or pages[0] < 1 or pages[-1] > d["pages"]):
            raise ValueError(f"Invalid manifest entry {d['id']}")


def verify(path, d):
    if path.is_symlink() or not path.is_file() or path.stat().st_size != d["bytes"]:
        raise ValueError("missing file, symlink or byte count mismatch")
    h = hashlib.sha256()
    with path.open("rb") as f:
        if f.read(5) != b"%PDF-":
            raise ValueError("missing PDF signature")
        f.seek(0)
        for block in iter(lambda: f.read(1024 * 1024), b""):
            h.update(block)
    if h.hexdigest() != d["sha256"]:
        raise ValueError("SHA-256 mismatch")


def acquire(folder, d, offline):
    dest = folder / (d["id"] + ".pdf")
    if offline or dest.exists() or dest.is_symlink():
        verify(dest, d)
        return
    with tempfile.TemporaryDirectory(dir=folder) as tmp:
        part = Path(tmp) / "download.part"
        subprocess.run(["curl", "-q", "--fail", "--silent", "--show-error",
                        "--location", "--proto", "=https", "--proto-redir", "=https",
                        "--retry", "2", "--max-time", "300", "--connect-timeout", "30",
                        "--max-filesize", str(d["bytes"]), "--output", str(part),
                        d["download_url"]], check=True)
        verify(part, d)
        os.link(part, dest)  # publish a verified file without replacing an existing path


def review_sheet(path, docs):
    # Never overwrite completed notes. A new output directory starts a fresh run.
    if path.exists():
        return
    with path.open("x", newline="", encoding="utf-8-sig") as fp:
        writer = csv.writer(fp)
        writer.writerow(["id", "title", "license", "source", "page_1based", "pdfkit_index",
                         "expected", "ordered_landmarks", "target_regions", "furniture",
                         "check", "build", "device", "OS", "actual_mode", "fallback_reason",
                         "order", "joins", "missing", "duplicates", "regions", "source_position",
                         "non_furniture_lines", "incorrectly_removed", "missed_furniture",
                         "protected_heading_errors", "verdict", "notes"])
        for d in docs:
            for p in d["checks"]:
                writer.writerow([d["id"], d["title"], d["rights"]["license"], p["page_url"],
                                 p["page"], p["page"] - 1, p["expected"],
                                 " → ".join(p["ordered_landmarks"]),
                                 " | ".join(x["kind"] + " " + x["target"] for x in p["regions"]),
                                 p["furniture"], p["check"]] + [""] * 17)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--holdout", action="store_true", help="Select only H01–H10")
    parser.add_argument("--verify-only", action="store_true", help="Offline, no changes")
    parser.add_argument("--out", type=Path, default=Path.home() / "DeepFolioCorpus")
    args = parser.parse_args()
    split = "holdout" if args.holdout else "development"
    manifest = json.loads(Path(__file__).with_name("deep-folio-corpus.json").read_text(encoding="utf8"))
    rows = [d for d in manifest["documents"] if d["split"] == split]
    validate(rows, args.holdout)
    folder = args.out.expanduser() / split
    print(f"{split} • {len(rows)} documents • {folder}")
    print("For noncommercial validation. Retain attribution and license notices.")
    if not args.verify_only:
        folder.mkdir(parents=True, exist_ok=True)
        review_sheet(folder / "review.csv", rows)
    errors = 0
    for d in rows:
        try:
            acquire(folder, d, args.verify_only)
            print(d["id"], "verified", flush=True)
        except (OSError, ValueError, subprocess.CalledProcessError) as e:
            errors += 1
            print(d["id"], "FAILED", e, file=sys.stderr)
    print(f"{len(rows) - errors}/{len(rows)} PDF files verified. No reader tests run.")
    return int(bool(errors))


if __name__ == "__main__":
    sys.exit(main())
