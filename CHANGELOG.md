# Changelog

## Unreleased

- Rename the app to BookPeek, with new bundle IDs. macOS treats it as a new app, so delete any older copy named EPUBQuickLookHost and check that BookPeek is enabled in your Quick Look extension settings.
- Add an app icon.
- Show why a book can't be previewed instead of Finder's generic icon.
- Keep previewing a book when a chapter is missing or damaged, with a short note in its place. Reading order entries that don't match a file are skipped.
- Replace the inline Contents trigger with a native Mac button.
- Remove the Start reading link from the book header.
- Accept the initial mouse click on preview content during activation.
- Remove unusable search controls after manual Finder keyboard input checks.
- Add a compact metadata/cover header and nested EPUB 3/EPUB 2 contents navigation, with safe chapter-heading fallback and no publisher JavaScript.
- Keep optional navigation bounded and tolerate missing, damaged, or unsafe optional assets; wrap long metadata in narrow Finder panes.

- Preserve encoded Unicode/literal-percent footnotes, inherited chapter language/direction, and reject encoded NUL paths before URL normalization.
- Sanitize referenced SVG images, preserve local paint/use references, embed safe local images, and bound recursive/repeated embedding without modifying sources.
- Reduce temporary rendering allocations and replace repeated text decoding with an encoding-aware XML entity scan.
- Adopt Swift 6 for project modules while retaining ZIPFoundation’s declared language mode.
- Add seven authored EPUB fixtures, deterministic URI mutations, native footnote and HTTP blocking checks, anonymous diagnostics, and reproducible performance benchmarks.
- Resolve EPUB images relative to each chapter, including encoded and Unicode filenames.
- Replace body slicing and regular-expression rewrites with bounded document parsing.
- Preserve chapter order, unique anchors, cross-chapter footnotes, RTL text, and inline SVG references.
- Restrict archive paths, reject symlinks and invalid ZIP checksums, and bound extraction and rendering work.
- Disable book scripts, external navigation, and remote resources; use a consistent offline reader stylesheet.
- Add cancellation, a preparation deadline, native loading/error feedback, and exactly-once completion after WebKit navigation.
- Clean temporary workspaces on failure, cancellation, and deallocation; reclaim abandoned workspaces without removing active previews.
- Give the remotely hosted Quick Look view a usable initial size to prevent blank Finder panels.
- Expose individual setup labels for accessibility and stable UI-test identification.
- Set the app and extension deployment targets to macOS 12, enable universal Release builds, and default to local ad-hoc signing without a development team.
- Update ZIPFoundation to 0.9.20 and lock the resolved version.
- Add parser/rendering regressions, WebKit lifecycle tests, a private-corpus checker, and macOS CI.
- Correct the source installation instructions and clarify the lack of a published installer.

## 1.0.0 — 2025-08-28

- Initial EPUB preview implementation (historical source milestone; no installer published).
