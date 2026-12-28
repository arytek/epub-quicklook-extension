# Review and improvement plan

Review date: 8 October 2026. Repository: [arytek/epub-quicklook-extension](https://github.com/arytek/epub-quicklook-extension).

## Findings and priorities

The implementation dates from 2025; the latest remote commit at review time was `0075bbb` (23 April 2026). There was one open issue, [#1: No release on Releases page](https://github.com/arytek/epub-quicklook-extension/issues/1), with installation, signing, and dependency-download questions. There were no published releases or open pull requests at review time. These observations are a dated snapshot.

The highest-priority failures were reproducible in small fixtures: images used the OPF directory instead of their chapter directory; percent escapes could be encoded twice; Unicode broke regular-expression replacement offsets; malformed body ordering could crash; and manifest paths could escape the book root. Preview completion occurred before final WebKit loading, temporary files were retained, and active book content had insufficient restrictions. The documented macOS 12 requirement also disagreed with the extension's 14.6 deployment setting, and the README offered an installer that did not exist.

The chosen product direction is a fast, consistent, offline reading preview with source installation first. Publisher styling fidelity and a complete reading app are separate future projects.

## Milestone 1 — Reliability and local development

Status: implemented on `fix/epub-preview-reliability`; validation is recorded in [TESTING.md](TESTING.md).

| Change | Outcome and acceptance criterion |
| --- | --- |
| Extract `EPUBPreviewCore` into a local Swift package | Parser and renderer run in independent tests and a local QA command; Xcode links the same implementation. |
| Resolve URLs against chapter files | Nested, percent-encoded, Unicode, root-relative, and fragment references resolve correctly without reading outside the extraction root. |
| Parse documents instead of slicing strings | Malformed HTML has a controlled fallback; chapters retain reading order; text, RTL, SVG, and footnotes remain readable. |
| Remap chapter IDs and links | Repeated publisher IDs become unique; footnotes and chapter links target the combined preview. |
| Sanitize and render offline | Book scripts/styles/active embeds are removed; JavaScript is off; CSP and a WebKit rule list restrict remote requests; navigation stays inside the preview. |
| Bound work | 10,000 entries, 256 MiB expanded data, 16 MiB per chapter, 32 MiB HTML, 256-level markup traversal, and a 20-second deadline; damaged and encrypted books return errors. |
| Manage temporary-file lifetime | Workspaces remain alive during rendering and are removed on teardown; stale directories older than 24 hours are reclaimed only when their lease is free. |
| Fix controller lifecycle | Parsing runs off the main actor; replacement/cancellation cannot finish the wrong request; success follows final navigation. |
| Improve build configuration | ZIPFoundation 0.9.20 is locked; both app targets use macOS 12; Release contains arm64 and x86_64; local signing needs no team; Info.plist is not copied as a resource. |
| Correct onboarding | Source installation is explicit, host guidance explains Finder usage, and a checked-in script builds/verifies the local app. |
| Establish validation | Core regressions, native WebKit lifecycle tests, a corpus checker, and CI replace starter tests. Private books remain outside version control. |

Native Finder registration and sample preview checks are complete on this Mac. Remaining release gates include the full accessibility/interaction checklist, Intel execution, and runtime coverage across supported macOS versions. A successful universal build proves architecture/deployment configuration, not runtime compatibility on every older OS.

## Milestone 2 — Compatibility, performance, and maintenance

Status: local foundation implemented and validated; external runtime/accessibility gates remain. Priority: high for those remaining gates.

Completed on 8 October 2026: seven authored fixture books; directory and ZIP coverage; deterministic path/markup regressions; standalone SVG sanitization with bounded, self-contained images; positive-controlled HTTP blocking; phase timings and anonymous benchmark reports; synthetic scaling measurements; and module-by-module Swift 6 migration. Compatibility tests found and fixed encoded NUL acceptance and double-encoded footnote fragments, and lost HTML-root language/direction. Allocation cleanup and an encoding-aware byte scan reduced the 8 MiB synthetic book's preparation from about 2.62 s to 0.14 s. See [Testing](TESTING.md) and [Performance](PERFORMANCE.md).

ZIPFoundation 0.9.20 remains the latest published release at this review date ([release](https://github.com/weichsel/ZIPFoundation/releases/tag/0.9.20)). Its Swift 5 mode remains independent of our Swift 6 modules; forcing the dependency into Swift 6 exposes mutable global constants. No fork or dependency-wide suppression was introduced.

The numbered items below retain the wider compatibility/maintenance backlog. Obfuscated-font metadata is covered; real font rendering remains out of scope. Cloud-backed/multi-file selection, broad random fuzzing, WebKit-inclusive memory profiling, VoiceOver, and older macOS/Intel execution still need evidence.

1. Expand the seven-book redistributable fixture corpus with further variants of EPUB 2 and 3, nested OPFs, SVG covers, RTL, footnotes, tables, missing assets, obfuscated fonts, mixed encodings, malformed files, and directory-style books. Record expected chapter counts and image targets. Do not redistribute the supplied private books.
2. Run the same corpus on macOS 12 and the current macOS, with an Intel machine or suitable VM as well as Apple silicon. Include Finder Space, reopening, rapid selection changes, multi-file selection, cloud-backed books, and accessibility navigation. Decide whether to retain macOS 12 based on evidence and maintenance cost.
3. Maintain the fresh-process preparation/RSS baselines and extend profiling to include WebKit processes and display latency on small and large books. The current full-book DOM approach is bounded but can hold source documents and output simultaneously. If memory or latency warrants it, add progressive chapters or windowed rendering while retaining offline behavior and footnote navigation.
4. Extend the deterministic regressions with broader randomized/property-based cases for ZIP paths, URI percent escapes, XML encodings, deeply nested documents, and malformed manifests. Assert no crash, no escape, bounded work, and cleanup. Keep pathological fixtures small and reproducible.
5. Referenced SVG sanitization and the positive-controlled local HTTP test are implemented. Expand SVG inheritance/view-fragment and CSS-token coverage, and repeat the resource-policy checks across WebKit versions.
6. Review ZIPFoundation updates and Swift toolchain warnings periodically. Upgrade one dependency/toolchain at a time, regenerate both lockfiles, and rerun the corpus. The current 0.9.20 version is a deliberate patch update, not a claim that future releases need no review.
7. Swift 6 language mode is adopted for our modules after the lifecycle and Sendable checks. Keep the module boundary with ZIPFoundation; review its upstream Swift 6 readiness before changing the dependency’s mode. Keep UI on the main actor and document the narrow lock-protected workspace exception. Avoid blanket concurrency suppressions.
8. Coarse preparation/load timings and opt-in anonymous CLI/benchmark export are implemented. Extend native error categories/support export if user reports warrant it. Keep log privacy defaults and give users a short bug-report template.

Acceptance: a documented OS/architecture matrix, reproducible performance baselines, clean application compiler diagnostics, and no regression in ordinary-book preparation or cleanup.

## Milestone 3 — Reading features

Status: metadata/cover and contents navigation implemented locally on 8 October 2026. Search is deferred and its controls removed after Finder keyboard entry failed manual checks; remaining features are pending. Priority: medium; continue one feature at a time with a usability check.

The reading header parses OPF title/creator/language and declared EPUB 2/3 cover images. The outline contains nested EPUB 3 nav or EPUB 2 NCX entries remapped into the combined document. A native Mac button controls it in the Finder preview; standalone HTML retains its disclosure. Invalid/non-spine targets are omitted; absent or unusable outlines fall back to chapter headings. Optional navigation is limited to 1 MiB, 1,000 entries, and 32 levels; labels are capped at 1,024 characters. Covers use the existing contained image/SVG sanitizer. Publisher JavaScript remains disabled; the hosted preview uses only fixed app-owned commands in an isolated WebKit world to control Contents. Guide-only cover pages, publisher styles, full keyboard/VoiceOver testing, and older-runtime checks remain outside this completed slice. See [Testing](TESTING.md).

| Feature | Benefit | Scope and prerequisites | Suggested effort |
| --- | --- | --- | --- |
| Book metadata and cover | Identify the book immediately | Parse OPF title/creator/language and EPUB 2/3 cover conventions; provide missing-data fallback; keep cover resolution contained. | 1–2 days |
| Table of contents | Navigate long books | Read EPUB 3 nav and EPUB 2 NCX; remap chapter fragments; provide a keyboard-accessible outline. | 2–4 days |
| Search (deferred) | Find passages | Native matching worked, but native and WebKit inputs rejected physical typing in Finder. Controls were removed at the owner’s request. Revisit only with a verified input design; a searchable host-app reader is a possible separate feature. | Deferred |
| Text size and spacing controls | Improve readability | Provide a small native toolbar with bounded choices; apply only app-owned styles; preserve zoom/scroll behavior. | 1–2 days |
| Keyboard and accessibility polish | Make navigation predictable | Verify VoiceOver reading order, focus, link labels, contrast, reduced motion, and RTL controls. | 2–3 days |
| Thumbnail extension | Show covers in Finder | Add Quick Look thumbnail target using the same package resolver; bound image decode and cache by file identity. | 2–4 days |
| Large-book progressive rendering | Reduce time and memory | Requires measured evidence; preserve footnotes and navigation while loading chunks. | 4–8 days |
| Fixed-layout option | Support illustrated books | Treat as a separate rendering mode with a stronger asset/style policy; do not dilute the safe default reader. | 1–2 weeks |

Avoid cloud services, analytics, DRM circumvention, and publisher JavaScript as defaults: none is required for the intended Finder preview.

## Milestone 4 — Public distribution

Priority: after compatibility gates. The immediate installation answer for issue #1 is the source workflow; it should not promise a dated installer.

1. Create an app icon and verify its sizes, contrast, and appearance in Finder, Dock, and Settings.
2. Finalize version/build numbering, release notes, third-party notices, and a supported-OS statement backed by runtime tests.
3. Obtain paid Apple Developer membership when ready. [Apple's membership comparison](https://developer.apple.com/support/compare-memberships/) lists Developer ID and notarization as program benefits. Local ad-hoc signing remains useful for development but does not replace public distribution signing.
4. Create a Developer ID distribution configuration without committing a team-specific setting into the local default. Manage signing/notarization credentials through protected CI secrets.
5. Archive the universal app, sign nested code, notarize, staple, and verify Gatekeeper behavior on a clean Mac. Package a DMG or ZIP and document installation/removal.
6. Publish a tagged release and update the README only after the asset exists. Reply to issue #1 and close it when the release/install experience is verified. Posting, pushing, and release publication require a separate explicit instruction.
7. Consider Homebrew distribution or update checking after a stable release pipeline; evaluate signing, supply-chain integrity, and ongoing maintenance before adding them.

Acceptance: a real downloadable asset, valid Developer ID signature and notarization, clean-Mac installation, Finder preview success, and accurate instructions.

## Recommended order

Continue the remaining OS/architecture/accessibility matrix while keeping the compatibility and performance checks in CI. Metadata and contents are implemented. Search is deferred at the owner’s request. Continue with text size and spacing controls, keyboard/accessibility polish, or thumbnails; revisit search only with a verified input design. Prepare paid distribution only after the preview is stable across the declared support matrix. Keep changes in brief, focused commits and use the repository owner's existing Git identity.
