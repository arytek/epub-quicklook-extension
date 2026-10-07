# Changelog

## Unreleased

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
