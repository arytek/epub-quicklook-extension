#!/usr/bin/env python3
"""Measure EPUB preparation in fresh Release processes; reports omit book names and paths."""
import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import platform
import statistics
import subprocess
import sys

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("sources", type=Path, nargs="+", help="EPUB files, directory books, or folders of EPUB files")
parser.add_argument("--runs", type=int, default=5)
parser.add_argument("--output", type=Path, help="Write JSON here instead of stdout")
args = parser.parse_args()
if not 1 <= args.runs <= 100:
    parser.error("--runs must be between 1 and 100")
repo = Path(__file__).resolve().parent.parent
env = dict(os.environ)
env.setdefault("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")
package = repo / "EPUBPreviewCore"
subprocess.run(["xcrun", "swift", "build", "--package-path", str(package), "-c", "release"], env=env, check=True, stdout=sys.stderr)
binary_dir = subprocess.check_output(["xcrun", "swift", "build", "--package-path", str(package), "-c", "release", "--show-bin-path"], env=env, text=True).strip()
binary = Path(binary_dir) / "epub-preview-check"
books = []
for source in args.sources:
    if source.is_dir() and not (source / "mimetype").exists() and not (source / "META-INF/container.xml").exists():
        books.extend(sorted(path for path in source.iterdir() if path.is_file() and path.suffix.lower() == ".epub"))
    else:
        books.append(source)
if not books:
    parser.error("No EPUB files found")
if args.output and args.output.resolve() in {book.resolve() for book in books}:
    parser.error("The output file must not overwrite a source book")
samples, summaries = [], []
for book_index, source in enumerate(books, 1):
    group = []
    for run in range(1, args.runs + 1):
        result = subprocess.run([str(binary), "--json", "--anonymous", "--", str(source.resolve())], env=env, capture_output=True, text=True)
        try:
            record = json.loads(result.stdout)[0]
        except (json.JSONDecodeError, IndexError, TypeError):
            # Do not export stderr, which may include paths or book content.
            record = {"error": f"Checker exited without a result (status {result.returncode})."}
        if not isinstance(record, dict) or (result.returncode and not record.get("error")):
            record = {"error": f"Checker returned an invalid result (status {result.returncode})."}
        record.update(book=f"book-{book_index}", sample=run)
        group.append(record)
        samples.append(record)
    successful = [record for record in group if not record.get("error")]
    summary = {"book": f"book-{book_index}", "successfulRuns": len(successful), "runs": args.runs}
    if successful:
        summary.update(chapters=successful[0]["chapters"], textCharacters=successful[0]["textCharacters"],
                       htmlBytes=successful[0]["metrics"]["htmlBytes"])
        for field in ("processPeakResidentBytes", "preparationProcessPeakResidentBytes"):
            summary["maximum" + field[0].upper() + field[1:]] = max(
                (record[field] for record in successful if record.get(field) is not None), default=None)
        summary["medianSeconds"] = {key: statistics.median(record["metrics"][key] for record in successful)
                                    for key in ("extractionSeconds", "packageSeconds", "renderingSeconds", "writingSeconds", "totalSeconds")}
        summary["medianVerificationSeconds"] = statistics.median(record["verificationSeconds"] for record in successful)
    summaries.append(summary)
def version(command):
    return subprocess.check_output(command, env=env, text=True).strip()
report = {"recordedAtUTC": datetime.now(timezone.utc).isoformat(), "configuration": "Release",
          "machine": platform.machine(), "macOS": platform.mac_ver()[0], "macOSBuild": version(["sw_vers", "-buildVersion"]),
          "xcode": version(["xcodebuild", "-version"]), "swift": version(["xcrun", "swift", "--version"]),
          "method": "One fresh process per sample; warm filesystem caches; peak RSS includes preparation and XML QA, excludes WebKit.",
          "summaries": summaries, "samples": samples}
serialized = json.dumps(report, indent=2, sort_keys=True) + "\n"
if args.output:
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(serialized)
else:
    sys.stdout.write(serialized)
sys.exit(1 if any(record.get("error") for record in samples) else 0)
