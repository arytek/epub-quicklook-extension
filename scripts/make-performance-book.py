#!/usr/bin/env python3
"""Create a synthetic text-only EPUB for repeatable scaling measurements."""
import argparse
import math
from pathlib import Path
import zipfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("output", type=Path)
parser.add_argument("--mebibytes", type=int, default=8, help="Approximate chapter-source size, 1...24 MiB")
args = parser.parse_args()
if not 1 <= args.mebibytes <= 24:
    parser.error("--mebibytes must be between 1 and 24")
# Keep each chapter near 256 KiB; use many paragraphs, not one giant text node.
paragraph = "<p>" + ("Synthetic benchmark text. " * 40) + "</p>"
count = math.ceil(args.mebibytes * 1024 * 1024 / len(paragraph.encode()))
chapters = math.ceil(count / 256)
items = '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>'
spine = ""
files = {"mimetype": "application/epub+zip", "META-INF/container.xml": '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'}
for index in range(chapters):
    path = f"chapter-{index}.xhtml"
    paragraphs = min(256, count - index * 256)
    files[path] = '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Synthetic chapter</title></head><body><h1>Synthetic benchmark chapter</h1>' + paragraph * paragraphs + '</body></html>'
    items += f'<item id="ch{index}" href="{path}" media-type="application/xhtml+xml"/>'
    spine += f'<itemref idref="ch{index}"/>'
files["book.opf"] = '<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">urn:fixture:synthetic-performance</dc:identifier><dc:title>Synthetic performance fixture</dc:title><dc:language>en</dc:language><meta property="dcterms:modified">2026-10-08T00:00:00Z</meta></metadata><manifest>' + items + '</manifest><spine>' + spine + '</spine></package>'
files["nav.xhtml"] = '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head><body><nav epub:type="toc"><ol><li><a href="chapter-0.xhtml">Start</a></li></ol></nav></body></html>'
if args.output.exists():
    parser.error("Choose a new output file; existing files are never overwritten")
args.output.parent.mkdir(parents=True, exist_ok=True)
with zipfile.ZipFile(args.output, "w") as archive:
    for name in ["mimetype"] + sorted(key for key in files if key != "mimetype"):
        info = zipfile.ZipInfo(name, (2026, 10, 8, 0, 0, 0))
        info.create_system = 3
        info.external_attr = 0o100644 << 16
        info.compress_type = zipfile.ZIP_STORED if name == "mimetype" else zipfile.ZIP_DEFLATED
        archive.writestr(info, files[name])
print(f"Created {chapters} chapters, {sum(len(value.encode()) for key, value in files.items() if key.startswith('chapter-'))} chapter-source bytes")
