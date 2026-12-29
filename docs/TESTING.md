# Testing BookPeek

## Automated checks

Use full Xcode rather than Command Line Tools alone:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcrun swift test --package-path EPUBPreviewCore
./scripts/test-preview.sh
./scripts/build-local.sh
```

The package tests include seven authored fixture books, each prepared as a directory and ZIP, plus 729 deterministic URI mutations, encoded NUL rejection, ZIP path collisions, standalone SVG filtering/cycles/size limits, encoded footnotes, inherited HTML-root language/direction, and encoding-safe entity scanning. They also cover path containment, chapter-relative/encoded/Unicode URLs, internal anchors, HTML fallback, removal of active content, RTL/SVG, entity declarations, encrypted chapters, corrupt ZIP/CRC, entry/size/time limits, cancellation, symlink rejection, and workspace cleanup/leases.

The native script generates redistributable fixture ZIPs from checked-in sources using Python 3.9 or later. The Xcode unit tests compile the extension's actual controller into the test bundle. They verify final document readiness, disabled JavaScript, ephemeral WebKit storage, cancellation, replacement, error handling, exactly-once completion, and temporary-file removal. They also render the seven authored ZIPs, navigate a Unicode footnote, and verify HTTP resource blocking with a loopback-only server. Positive controls load resources before testing and after removing the rule list; raw generated test markup without CSP isolates the rule list from the sanitizer. The script runs the built test bundle directly and was verified while the Mac was locked. The separate UI test checks the host's setup guidance and requires an unlocked desktop. Xcode 27's XCTest libraries require a newer test runtime than the app's macOS 12 deployment target; older-OS app validation should use an appropriate Xcode/runtime combination.

## Private sample books

Do not commit copyrighted books or generated previews. Test a local folder explicitly:

```sh
EPUB_TEST_BOOKS_DIRECTORY='/path/to/books example' \
  xcrun swift test --package-path EPUBPreviewCore
xcrun swift run --package-path EPUBPreviewCore epub-preview-check \
  '/path/to/book.epub' '/path/to/another.epub'
```

The checker reports chapter count, extracted text length, image references (including SVG image elements), and preparation time. Image-only chapters are valid; their readable assets are checked without requiring text. `--json` adds per-phase timings and process peak RSS; `--anonymous` replaces filenames with labels and suppresses path-bearing error descriptions. `--repeat N` accepts 1–100 QA repetitions. It verifies that rewritten local images exist and removes the preview afterward. It does not modify input books or print their contents. Without the environment variable, the corpus test skips; synthetic regressions still run.

## Manual release checklist

- Run `./scripts/make-dmg.sh`, download or copy the `.dmg` as a new user would, drag BookPeek into Applications and open it once. Follow the README steps for the macOS warning.
- In Finder press Space on a small book, an image-heavy book, and a long book. Check chapter ordering, covers/images, footnotes, tables, RTL, selection/copy, scrolling, and light/dark appearance.
- Rapidly move between files and close/reopen Quick Look. Confirm no stale content, delayed wrong completion, or growing temporary directories.
- Preview a damaged file and an encrypted fixture; confirm the preview shows the reason rather than a blank window or Finder's generic icon.
- Preview a book with one missing chapter; confirm its place shows a short note and the other chapters still work.
- Verify publisher scripts and remote resources remain disabled; confirm internal links work and external links do not leave the preview.
- Check VoiceOver focus/reading order and keyboard navigation.
- Repeat on the oldest supported macOS and on Intel. Build architecture checks alone are insufficient.

## Review validation — 8 October 2026

- Core suite: 39 tests passed, including the optional private corpus, seven authored books as directories/ZIPs, encoding regressions, and deterministic URI mutations.
- Supplied corpus: three ZIP EPUBs, 124 chapters total; generated text was nonempty and all rewritten local images existed. Input books remain outside the repository.
- Debug app/extension build: passed with local signing.
- Universal Release: app and extension contain `x86_64` and `arm64`; nested local signatures passed `codesign --verify --deep --strict`.
- Native WebKit: eight controller tests passed, including nonzero initial layout, all seven authored EPUB ZIPs, all three private books, successful image decoding, Unicode footnote navigation, and observed HTTP blocking with positive controls. The suite ran directly with Xcode’s XCTest runner.
- Fresh package resolution: ZIPFoundation 0.9.20 fetched successfully with the package repository cache disabled.
- Finder Space: verified all three sample covers render from the locally installed app in `~/Applications`; scrolling into body text was verified using the preview scrollbar. Closing/reopening previews and switching selection were exercised.
- Native integration uncovered a zero-sized initial view that could produce a blank Finder panel. The view now starts at 900×1100 and resizes with its host; a regression test covers that layout.
- Registration: duplicate test-build registrations were removed for this bundle only, and `pluginkit` selected the persistent installed app. Existing app files and unrelated extensions were preserved.
- macOS initially blocked sandbox startup because the old container belonged to the former development signing team. The user approved the system prompt; local signing then worked without a paid account.
- Host setup screen: visually and through accessibility verified. Stable accessibility identifiers were added for the title and Finder instruction. XCTest UI automation could not initialize on this Mac (`Timed out while enabling automation mode`), so no automated UI pass is claimed.
- Swift 6: app, extension, core, CLI, and tests migrated module by module and passed. Globally forcing Swift 6 into ZIPFoundation 0.9.20 fails on its mutable globals; its declared Swift 5 mode is preserved, with no dependency edits or blanket concurrency suppressions.
- Finder after migration: the installed universal Swift 6 app rendered the authored standalone SVG cover, including its embedded raster image and missing-image alternative text. The final HTML-root RTL fix passed native WebKit tests and Finder Quick Look: Arabic text and the table inherit right-to-left layout. The final Release build was installed, its extension binary matched the built binary, and strict signature verification passed; only the persistent installed extension remains registered.
- CLI: all seven generated EPUBs passed. JSON, repetition, image-only input, invalid options, and anonymous error output were checked.
- VoiceOver, light-mode appearance, manual Finder footnote interaction, and the full release checklist remain future checks.
- Older macOS and Intel execution have not been tested. macOS 12 is a deployment target pending the runtime matrix.


See [PERFORMANCE.md](PERFORMANCE.md) for the five-run Release baseline and reproducible synthetic scaling measurements. Older Xcode versions, including the declared 16.4 minimum, have not been exercised in this review.

## Runtime matrix

| Runtime | Architecture | Evidence | Status |
| --- | --- | --- | --- |
| macOS 27.0.1 | Apple silicon | Core/native suites, supplied and authored corpus, Finder samples, local signatures | Verified for the checks above |
| macOS 27.0.1 | Intel | Universal compilation only; Rosetta is unavailable on this Mac | Execution pending |
| macOS 12 | Apple silicon and Intel | App/extension deployment target and universal build only | Execution pending |
| Other supported older macOS releases | Apple silicon and Intel | No runtime available in this review | Execution pending |

Do not infer runtime support from deployment settings alone. Cross-version tests should record macOS build, Xcode version, architecture, corpus, and manual-check results.

## Reading features validation — 8 October 2026

- Core: 45 tests passed, including the supplied books. Added metadata escaping/order/fallback, EPUB 2/3 cover resolution and SVG filtering, nested EPUB 3/NCX navigation, Unicode fragments, non-spine/unsafe target removal, damaged/entity-bearing navigation fallback, and label/entry/depth limits.
- Native WebKit: nine tests passed. The new check expands native contents, navigates to a Unicode section and back, and keeps publisher JavaScript disabled. Long metadata fits a 200-point preview without horizontal document overflow.
- All seven generated authored EPUB archives passed the checker. Chapter text metrics remain scoped to the reading content; new header/navigation text is outside `main`.
- Five fresh Release runs per supplied book all succeeded: median preparation approximately 101 ms, 82 ms, and 89 ms. These observations are comparable in scale to the earlier baseline, not a guarantee; anonymous raw reports remain ignored in `DerivedData`.
- Universal Release build and nested signature verification passed. Finder displayed the metadata/SVG cover and exposed a native summary and labelled contents landmark through accessibility; its disclosure expanded through the accessibility control. Full keyboard and VoiceOver validation remain pending because automated keyboard input returned focus to Finder. The user reported the Mac had locked during the earlier interrupted interaction check. After unlocking, the final installed app rendered the authored EPUB 2 fixture and a supplied long book. Contents expanded, its chapter links navigated within the same preview, a late-chapter jump visibly scrolled into body text, and Back to contents returned to navigation. The authored Unicode footnote also navigated to its remapped target. Rebinding the automation can still lose the remote preview input context or produce an empty capture; full keyboard/VoiceOver checks remain pending. No private book text, filenames, or captures were added to the repository.

The [EPUB specification](https://www.w3.org/TR/epub-33/) informs metadata, navigation, and cover declarations. Only contained chapter targets are linked in the generated outline; book scripts, styles, and remote resources stay restricted.

## Search validation — 8 October 2026

- Native WebKit: 12 tests passed, including all seven authored ZIPs and the three private books. Search checks cover case-insensitive Unicode text across inline elements, selection and scrolling, both wrap directions, no matches, search-as-you-type debounce, rapid query replacement, query bounds, clearing, disabled publisher scripts, replacement, teardown, and a 200-point toolbar layout.
- Search uses the public [WebKit find API](https://developer.apple.com/documentation/webkit/wkwebview/find(_:configuration:)) to select and reveal the current match. It does not count or highlight every match. Queries are passed as native API data, are capped at 512 characters, and are not logged or persisted.
- Clearing uses a fixed app-owned command in an isolated WebKit content world to remove the old selection. It never interpolates search text or enables publisher JavaScript; the test verifies that source scripts remain inactive.
- Universal Release build and nested signature verification passed. The core parser/renderer is unchanged; its 45-test validation remains recorded above.
- The Release build was installed in `~/Applications`; strict installed signature verification passed and only that copy remains registered. Finder Quick Look displayed the native search controls and labels, selected matching text in the 1 MiB authored stress book, moved to next/previous matches, wrapped backward to the last match with the scrollbar at the bottom, and wrapped forward to the first match at the top. No-match feedback disabled navigation and removed the selection; the clear button reset the field/status. These checks supplied the search query through accessibility value setting; they did not verify keyboard entry. The user subsequently confirmed that physical typing does not enter text in the field. Search input in Finder is therefore failing despite the programmatic search checks passing. Return/Shift-Return and VoiceOver behavior remain unverified.


## Interaction follow-up — 8 October 2026

- The owner confirmed that physical typing failed in both the native search field and a temporary WebKit input. At the owner's request, the search controls and their UI implementation were removed. The earlier search results above describe the programmatic trial, not the current shipped interface.
- Removed the Start reading header link. The WebKit view now fills the initial preview bounds, with no toolbar gap. It accepts an initial mouse click during activation; this does not automatically steal keyboard focus from Finder.
- Core: 45 tests passed, including the supplied private EPUBs. Native: 9 tests passed after removing the three search-specific tests and updating the toolbar layout expectation. Metadata, chapter/footnote navigation, offline resource blocking, readable completion, replacement, cancellation, and cleanup remain covered.
- Expanding and collapsing Contents with forced layout took 0–1 ms in the latest run over the three private books. This isolates document layout and does not measure Finder's remote input delivery. In the final installed Finder preview, one coordinate click opened Contents and the next closed it; screenshots confirmed the state changes even when the remote accessibility tree lagged. The search toolbar and Start reading link were visibly absent.
- Universal Release build and strict nested signature verification passed. The clean build was installed in `~/Applications`; only its extension remains registered. Temporary input fields, event diagnostics, and focus probes are absent from the final source/build. Private EPUB content and captures remain outside version control.


## Contents response — 8 October 2026

The owner reported that the inline Contents disclosure still took about two seconds to become visible. The earlier forced-layout measurement and screenshot checks did not establish click-to-visible latency in Finder.

- Replaced the hosted HTML trigger with a native Mac Contents button. It updates its pressed state immediately and shows/hides the existing outline through fixed app-owned code in an isolated WebKit content world. Publisher scripts remain disabled. Standalone generated HTML retains its normal disclosure.
- Back to contents reveals the outline before fragment navigation; loading, failure, replacement, and teardown reset the native control. Request/revision checks prevent stale callbacks from changing the current control state.
- Native: 10 tests passed, including seven authored EPUBs and three private books. Checks cover the native button, open/close, chapter targets, the footer from a collapsed outline, narrow layout, publisher-script blocking, rapid clicks, replacement, and teardown. Core rendering is unchanged; its preceding 45-test result remains applicable.
- The owner reopened the installed preview and confirmed that the contents appear immediately with the native button. This is physical Finder input validation, rather than programmatic disclosure toggling.
- The final universal Release build and strict installed signatures passed; only the app in `~/Applications` remains registered. Local Contents timing logs measure action-handler-to-DOM completion, not complete input-to-paint latency, and contain no book content or query text.

## 1.1.0 beta — 29 December 2026

Checked on macOS 27.3.1 with Apple silicon.

- The beta was installed in Applications from `BookPeek-1.1.0-beta.dmg`, marked as an internet download so macOS blocked it like it would for a new user. The owner allowed it and confirmed that previews work.
- The new README screenshot shows that build, with a preview in both the Space window and Finder's preview pane.
- The installed app is identical to the one in the `.dmg`, its signature is valid and it's the only BookPeek extension registered.
- Core: 49 tests run, 1 skipped. Native: 11 tests run, 1 skipped. No failures. The skipped tests need the private sample books.
- Intel Macs, older macOS versions, VoiceOver and the rest of the manual release checklist haven't been checked for this build.
