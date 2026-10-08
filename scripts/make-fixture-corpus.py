#!/usr/bin/env python3
"""Package authored fixture sources for Finder and native WebKit checks."""
import argparse
import json
from pathlib import Path
import zipfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("output", type=Path)
args = parser.parse_args()
fixtures = Path(__file__).resolve().parent.parent / "EPUBPreviewCore/Tests/EPUBPreviewCoreTests/Fixtures"
if args.output.resolve().is_relative_to(fixtures.resolve()):
    parser.error("Write generated EPUBs outside the fixture source directory")
args.output.mkdir(parents=True, exist_ok=True)
for entry in json.loads((fixtures / "catalog.json").read_text()):
    book = fixtures / entry["name"]
    destination = args.output / (entry["name"] + ".epub")
    with zipfile.ZipFile(destination, "w") as archive:
        files = [book / "mimetype"] + sorted(path for path in book.rglob("*") if path.is_file() and path.name != "mimetype")
        for path in files:
            info = zipfile.ZipInfo(path.relative_to(book).as_posix(), (2026, 10, 8, 0, 0, 0))
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            info.compress_type = zipfile.ZIP_STORED if path.name == "mimetype" else zipfile.ZIP_DEFLATED
            archive.writestr(info, path.read_bytes())
    print(destination)
