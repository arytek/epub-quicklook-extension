# Authored EPUB regression corpus

These tiny fixture sources were created for this repository and use its license. They contain no supplied private books. The catalog records expected chapter counts, preserved text, and HTML image-element counts (including missing-image fallbacks).

Tests read each directory and also ZIP its contents to exercise both import paths. `scripts/make-fixture-corpus.py` creates EPUB ZIP files with `mimetype` first and uncompressed for manual Finder checks. EPUB 2/3 metadata and navigation are included; this is a renderer regression corpus, not an EPUBCheck conformance claim. Deliberately damaged markup, placeholder fonts, and hostile SVG content exercise repair and filtering.

Coverage: nested packages, Unicode/percent escapes, footnotes, inherited RTL/language, tables, image-only chapters, gradients, local SVG references, UTF-16/Latin-1, malformed HTML, obfuscated-font metadata, SVG spine pages, standalone SVG assets, missing images, and external/active resource removal.
