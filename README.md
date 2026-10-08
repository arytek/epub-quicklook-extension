# EPUB Quick Look

Preview `.epub` books directly in Finder with **Space**. The extension shows the book’s title, authors, language, and declared cover, with a collapsible table of contents. Chapters remain in reading order, local images and internal footnotes work offline, and the layout follows your Mac’s light or dark appearance.

![Preview](docs/screenshot.png)

## Reading a preview

Expand **Contents** to jump to a chapter or section. EPUB 3 navigation and EPUB 2 NCX outlines retain their nesting; books without a usable outline use chapter headings or numbered chapters. **Start reading** skips the header, and **Back to contents** at the end returns to navigation.

Type in **Search book** to find text in the preview. Search ignores case, selects the current match, and scrolls it into view. Use the arrow buttons for previous/next matches; navigation wraps at either end. Return searches forward and Shift-Return searches backward. **No matches** indicates an unsuccessful search. Clear the field to remove the selection. Queries are limited to 512 characters and reset when you switch books or close the preview.

The header uses OPF title/creator/language metadata and EPUB 3 `cover-image` or EPUB 2 `meta name="cover"` image declarations. Missing titles display “Untitled book”; missing covers and optional damaged outlines do not prevent reading. Navigation only targets chapters included in the preview. Publisher JavaScript remains disabled.

## Requirements

- macOS 12 or later; Intel and Apple silicon builds.
- Xcode 16.4 or later to build this project.
- Internet access for the initial ZIPFoundation package download. Reading previews is offline.

The app and extension target macOS 12. Runtime verification on older macOS versions is still needed; see [Testing](docs/TESTING.md).

## Installation

**Install from source for now.** There is no published installer on the [Releases page](https://github.com/arytek/epub-quicklook-extension/releases). Progress is tracked in [issue #1](https://github.com/arytek/epub-quicklook-extension/issues/1).

A paid Apple Developer membership is **not required** to build and run locally. The project uses Xcode’s **Sign to Run Locally** identity and has no hard-coded development team. This local signature is not Developer ID signing or notarization; a public notarized release requires membership in the [Apple Developer Program](https://developer.apple.com/support/compare-memberships/).

### Build with Xcode

1. Clone this repository:
   ```sh
   git clone https://github.com/arytek/epub-quicklook-extension.git
   cd epub-quicklook-extension/EPUBQuickLookHost
   ```
2. Open `EPUBQuickLookHost.xcodeproj`. Allow Swift Package Manager to resolve dependencies.
3. Choose the **EPUBQuickLookHost** scheme and **My Mac**, then build and run. Keep both targets set to **Sign to Run Locally**; no team is needed.
4. For a persistent installation, build Release, reveal `EPUBQuickLookHost.app` under Products, and copy it to `/Applications` or `~/Applications`. Open the installed app once. Keep the app there: it contains the extension.
5. Enable **EPUBQuickLook** in your Mac’s Quick Look extension settings. On recent macOS versions this is **System Settings → General → Login Items & Extensions → Quick Look**. Older versions place Extensions elsewhere; search Settings for “Extensions”. [Apple’s settings guide](https://support.apple.com/en-au/guide/mac-help/-mtusr003/mac) describes the current location.
6. Select an EPUB in Finder and press **Space**. The host window can be closed after setup.

### Build from Terminal

From the project directory:

```sh
./scripts/build-local.sh
```

The script builds both architectures, signs locally, verifies the nested signature, and prints the app path under `DerivedData/Build/Products/Release`. It does not install the app or change system settings. Copy that app to your Applications folder and follow steps 5–6 above.

If Xcode is installed somewhere else, set `DEVELOPER_DIR` to its `Contents/Developer` folder. This avoids changing the system-wide `xcode-select` setting.

## Supported books and limits

- ZIP-based EPUBs and Apple-style EPUB directories.
- Chapters, headings, tables, images, RTL text, and internal chapter/footnote links.
- SVG content is supported within the restricted reader layout. Referenced SVG images are sanitized and made self-contained; embedded work is bounded and source files are preserved.
- Book scripts, external links, remote resources, and publisher CSS are disabled. Missing images retain their alternative text.
- DRM-encrypted chapters are reported clearly; use their authorized reading app.
- Preview limits: 10,000 entries, 256 MiB expanded content, 16 MiB per chapter, 32 MiB generated HTML, and a 20-second preparation/load deadline. Larger books should be opened in a reading app.

This is a reading preview. Fixed-layout fidelity, embedded fonts, multimedia, and interactive EPUB features are outside the current scope.

## Troubleshooting

- **Extension absent:** confirm that the installed host app contains `Contents/PlugIns/EPUBQuickLook.appex`, open the host once, and check the extension toggle. To inspect registration without changing it:
  ```sh
  pluginkit -m -A -D -p com.apple.quicklook.preview | rg EPUBQuickLook
  ```
  Use `grep EPUBQuickLook` if `rg` is not installed. Multiple copies may point to an old build; keep one persistent installed app and run it again after updating. `pluginkit -m -v -i arytek.EPUBQuickLookHost.EPUBQuickLook` shows the selected copy’s path. A `!` prefix means debugger use; `+` means normal enabled use.
- **Package download fails:** ZIPFoundation is public and does not require a GitHub token. Verify internet/proxy access to GitHub, then use Xcode’s **File → Packages → Resolve Package Versions**. Package versions are locked in both the Xcode workspace and `EPUBPreviewCore/Package.resolved`.
- **Switching from an older development signature:** macOS may ask whether the local build can access the extension’s existing app data. Review and allow that prompt if you want to keep using the old container. Until it is answered, the extension can wait before its preview code starts. A paid developer account is not needed for this local build.
- **Signing asks for a team:** use the committed local-signing settings, or the Terminal script. Developer ID export is a separate release workflow.
- **Preview fails or stays blank:** try another DRM-free EPUB and see [Testing](docs/TESTING.md). Error and timing logs use subsystem `arytek.EPUBQuickLookHost`, category `Preview`; file paths are logged privately. Include your macOS/Xcode versions and a redistributable sample when reporting a bug.

## Development

Our app, extension, core, CLI, and tests use Swift 6 language mode. ZIPFoundation uses the language mode declared by its own package.

The standalone `EPUBPreviewCore` package owns parsing, bounded extraction, resource resolution, sanitization, and temporary-file lifetime. The extension handles native loading/error UI, cancellation, and offline WebKit rendering.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcrun swift test --package-path EPUBPreviewCore
```

See [Testing](docs/TESTING.md), [Performance](docs/PERFORMANCE.md), [Roadmap](docs/ROADMAP.md), and [Changelog](CHANGELOG.md) for validation, remaining improvements, and feature priorities.

## Credits and license

[Aryan Nateghnia (Arytek)](https://github.com/arytek) · [ZIPFoundation](https://github.com/weichsel/ZIPFoundation) · MIT
