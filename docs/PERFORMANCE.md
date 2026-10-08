# Performance baseline — 8 October 2026

Measurements on this Mac: Apple silicon, macOS 27.0.1, Xcode 27.0, Apple Swift 6.4, Swift 6 language mode, Release optimization. ZIPFoundation retains its own declared Swift 5 language mode.

Each row uses five fresh checker processes with warm filesystem caches. Timings use the monotonic system clock. Preparation covers workspace setup, extraction, package validation, rendering, and index writing; verification parses the generated document afterward. Phase medians are independent and need not sum exactly to the total median.

Peak RSS is the largest `getrusage` process high-water mark among those five runs. The preparation column is sampled before XML QA; the full-check column includes QA allocations. Neither includes WebKit processes, Finder startup, or system file-provider downloads. These are observed baselines, not performance guarantees or limits.

## Supplied corpus

Book labels are anonymous; names, paths, and contents are omitted from exported benchmark reports. The private books and raw reports stay outside version control.

| Book | Chapters | HTML bytes | Extraction | Package | Rendering | Total | Preparation peak RSS | Full-check peak RSS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| book-1 | 37 | 422,011 | 16.2 ms | 5.0 ms | 80.5 ms | 103.7 ms | 17.0 MiB | 27.0 MiB |
| book-2 | 47 | 349,647 | 39.5 ms | 5.2 ms | 36.9 ms | 86.0 ms | 14.8 MiB | 22.1 MiB |
| book-3 | 40 | 429,110 | 17.1 ms | 4.8 ms | 70.3 ms | 94.5 ms | 16.0 MiB | 26.0 MiB |

All 15 supplied-book runs succeeded, preserving the previous chapter and text counts.

## Synthetic scaling

The authored generator uses text-only chapters near 256 KiB, with many paragraphs. The 1 MiB source contains 4 chapters and 1,049,670 chapter-source bytes; the 8 MiB source contains 32 chapters and 8,394,219 bytes. They do not represent every publisher's document complexity or an image-heavy book.

The comparison uses the same compiler, Swift 6 language mode, dependency version, and input files. “Before” is the stage's earlier source snapshot, before allocation pools and the byte-based entity scan. “After” is the final implementation. The table compares the cumulative change; allocator variation prevents attributing every byte to one change.

| Source target | Before preparation | After preparation | Before full-check peak RSS | After preparation peak RSS | After full-check peak RSS |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1 MiB | 0.329 s | 0.022 s | 33.4 MiB | 16.8 MiB | 27.4 MiB |
| 8 MiB | 2.616 s | 0.135 s | 178.6 MiB | 63.2 MiB | 135.4 MiB |

The main avoidable cost was decoding every chapter into multiple encodings for case-insensitive entity searches. A bounded byte scan now recognizes ASCII-compatible and correctly aligned UTF-16/32 XML tokens, including both byte orders and BOM-free data. Encoding and false-positive regressions cover that scan. Preparation and chapter allocation pools also drain temporary Foundation objects on worker threads.

Keep the current full-book renderer for ordinary books. Progressive/windowed rendering remains a candidate for much larger or more complex books, pending WebKit-inclusive memory profiling and an older-OS matrix. Preparation of the 8 MiB text fixture is now fast enough that a larger rendering rewrite is not justified by latency alone.

## Reproduce

From the project root:

```sh
./scripts/benchmark-preview.py --runs 5 \
  --output DerivedData/private-corpus-performance.json '/path/to/books example'

./scripts/make-performance-book.py DerivedData/StressBooks/one-mib.epub --mebibytes 1
./scripts/make-performance-book.py DerivedData/StressBooks/eight-mib.epub --mebibytes 8
./scripts/benchmark-preview.py --runs 5 \
  --output DerivedData/synthetic-performance.json \
  DerivedData/StressBooks/one-mib.epub DerivedData/StressBooks/eight-mib.epub
```

The benchmark script builds Release, launches each sample in a fresh process, and exports anonymous JSON. It requires Python 3.9 or later and full Xcode. The synthetic generator refuses to overwrite an existing file; choose a new filename for regeneration. Reports under `DerivedData` are ignored. The CLI's `--repeat` option is useful for QA, but its memory high-water mark spans all repeats; use the benchmark script for fresh-process comparisons.
