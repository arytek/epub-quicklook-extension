# Testing EPUB Quick Look

## Automated checks

Use full Xcode rather than Command Line Tools alone:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcrun swift test --package-path EPUBPreviewCore
./scripts/test-preview.sh
./scripts/build-local.sh
```

The package tests cover path containment, chapter-relative/encoded/Unicode URLs, internal anchors, HTML fallback, removal of active content, RTL/SVG, entity declarations, encrypted chapters, corrupt ZIP/CRC, entry/size/time limits, cancellation, symlink rejection, and workspace cleanup/leases.

The Xcode unit tests compile the extension's actual controller into the test bundle. They verify final document readiness, disabled JavaScript, ephemeral WebKit storage, cancellation, replacement, error handling, exactly-once completion, and temporary-file removal. The script runs the built test bundle directly and was verified while the Mac was locked. The separate UI test checks the host's setup guidance and requires an unlocked desktop. Xcode 27's XCTest libraries require a newer test runtime than the app's macOS 12 deployment target; older-OS app validation should use an appropriate Xcode/runtime combination.

## Private sample books

Do not commit copyrighted books or generated previews. Test a local folder explicitly:

```sh
EPUB_TEST_BOOKS_DIRECTORY='/path/to/books example' \
  xcrun swift test --package-path EPUBPreviewCore
xcrun swift run --package-path EPUBPreviewCore epub-preview-check \
  '/path/to/book.epub' '/path/to/another.epub'
```

The checker reports chapter count, extracted text length, image references, and preparation time. It verifies that rewritten local images exist and removes the preview afterward. It does not modify input books or print their contents. Without the environment variable, the corpus test skips; synthetic regressions still run.

## Manual release checklist

- Build/run the host; place one persistent copy in Applications and enable its Quick Look extension.
- In Finder press Space on a small book, an image-heavy book, and a long book. Check chapter ordering, covers/images, footnotes, tables, RTL, selection/copy, scrolling, and light/dark appearance.
- Rapidly move between files and close/reopen Quick Look. Confirm no stale content, delayed wrong completion, or growing temporary directories.
- Preview a damaged file and an encrypted fixture; confirm a clear error rather than blank or partial success.
- Verify publisher scripts and remote resources remain disabled; confirm internal links work and external links do not leave the preview.
- Check VoiceOver focus/reading order and keyboard navigation.
- Repeat on the oldest supported macOS and on Intel. Build architecture checks alone are insufficient.

## Review validation — 8 October 2026

- Core suite: 28 tests passed, including the optional private corpus test.
- Supplied corpus: three ZIP EPUBs, 124 chapters total; generated text was nonempty and all rewritten local images existed. Input books remain outside the repository.
- Debug app/extension build: passed with local signing.
- Universal Release: app and extension contain `x86_64` and `arm64`; nested local signatures passed `codesign --verify --deep --strict`.
- Native WebKit: five controller tests passed, including actual rendering of all three sample books and successful image decoding. The suite ran directly with Xcode’s XCTest runner while the desktop was locked.
- Fresh package resolution: ZIPFoundation 0.9.20 fetched successfully with the package repository cache disabled.
- Finder Space, extension registration from the final installed app, and host UI automation remain unverified because the Mac was locked during this review.
- Older macOS and Intel execution have not been tested. macOS 12 is a deployment target pending the runtime matrix.


Private-corpus preparation measurements on this Mac (macOS 27.0.1, Xcode 27.0):

| Book | Chapters | Text characters | Rewritten images | Preparation |
| --- | ---: | ---: | ---: | ---: |
| Meditations | 37 | 326,847 | 3 | 0.27 s |
| Tufti the Priestess | 47 | 299,382 | 49 | 0.18 s |
| What Tufti Didn't Say | 40 | 326,963 | 0 | 0.24 s |

These single-run timings cover extraction and HTML preparation, not Finder startup or total WebKit display latency. They are a baseline, not a performance guarantee.
