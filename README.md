# BookPeek

**EPUB previews for Finder.** Preview `.epub` books directly in Finder with **Space**. The extension shows the book’s title, authors, language, and declared cover, with a collapsible table of contents. Chapters remain in reading order, local images and internal footnotes work offline, and the layout follows your Mac’s light or dark appearance.

![An EPUB previewed with BookPeek in a Quick Look window and in Finder’s preview pane](docs/screenshot.png)

## Reading a preview

Click the native **Contents** button at the top of the preview to show or hide the outline and jump to a chapter or section. EPUB 3 navigation and EPUB 2 NCX outlines retain their nesting; books without a usable outline use chapter headings or numbered chapters. **Back to contents** at the end returns to navigation.

Search isn't included yet, because typing doesn't reach the preview in Finder.

The header uses OPF title/creator/language metadata and EPUB 3 `cover-image` or EPUB 2 `meta name="cover"` image declarations. Missing titles display “Untitled book”; missing covers and optional damaged outlines do not prevent reading. Navigation only targets chapters included in the preview. Publisher JavaScript remains disabled.

## Requirements

- macOS 12 or later, on Intel or Apple silicon.

This beta has only been tested on Apple silicon with macOS 27. If you try it on an older version or an Intel Mac, please [open an issue](https://github.com/arytek/epub-quicklook-extension/issues) and say how it went.

## Installation

1. Download **BookPeek-1.1.0-beta.dmg** from the [Releases page](https://github.com/arytek/epub-quicklook-extension/releases).
2. Open it and drag **BookPeek** into **Applications**. If you have an older copy named EPUBQuickLookHost, delete it.
3. Open **BookPeek** from Applications. macOS will block it the first time, because this beta isn't notarized by Apple. To allow it:
   - **macOS 15 or later:** close the warning, open **System Settings → Privacy & Security**, scroll down to the message about BookPeek and click **Open Anyway**.
   - **macOS 12 to 14:** Control-click BookPeek in Applications, choose **Open**, then click **Open** again.
4. Select an EPUB in Finder and press **Space**. You can close the BookPeek window, but keep the app in Applications.

If you'd rather not bypass the warning, you can build the app yourself instead.

## Build from source

You need Xcode 16.4 or later, and an internet connection the first time to download ZIPFoundation. A paid Apple Developer membership is **not required**. The project uses Xcode’s **Sign to Run Locally** identity and has no hard-coded development team.

### Build with Xcode

1. Clone this repository:
   ```sh
   git clone https://github.com/arytek/epub-quicklook-extension.git
   cd epub-quicklook-extension
   ```
2. Open `EPUBQuickLookHost.xcodeproj`. Allow Swift Package Manager to resolve dependencies. The project and schemes keep the original EPUBQuickLook names.
3. Choose the **EPUBQuickLookHost** scheme and **My Mac**, then build and run. Keep both targets set to **Sign to Run Locally**; no team is needed.
4. For a persistent installation, build Release, reveal `BookPeek.app` under Products, and copy it to `/Applications` or `~/Applications`. Open the installed app once. Keep the app there: it contains the extension.
5. Select an EPUB in Finder and press **Space**. The BookPeek window can be closed after setup.

### Build from Terminal

From the project directory:

```sh
./scripts/build-local.sh
```

The script builds both architectures, signs locally, verifies the nested signature, and prints the app path under `DerivedData/Build/Products/Release`. It does not install the app or change system settings. Copy that app to your Applications folder, open it once and follow step 5 above.

If Xcode is installed somewhere else, set `DEVELOPER_DIR` to its `Contents/Developer` folder. This avoids changing the system-wide `xcode-select` setting.

## Supported books and limits

- ZIP-based EPUBs and Apple-style EPUB directories.
- Chapters, headings, tables, images, RTL text, and internal chapter/footnote links.
- SVG content is supported within the restricted reader layout. Referenced SVG images are sanitized and made self-contained; embedded work is bounded and source files are preserved.
- Book scripts, external links, remote resources, and publisher CSS are disabled. Missing images retain their alternative text.
- Missing or damaged chapters show a short note, and the rest of the book stays readable.
- If a book can't be previewed, such as one with DRM-encrypted chapters, the preview shows the reason. Open encrypted books in their authorized reading app.
- Preview limits: 10,000 entries, 256 MiB expanded content, 16 MiB per chapter, 32 MiB generated HTML, and a 20-second preparation/load deadline. Larger books should be opened in a reading app.

This is a reading preview. Fixed-layout fidelity, embedded fonts, multimedia, and interactive EPUB features are outside the current scope.

## Troubleshooting

- **Previews don't appear:** check that **BookPeek** is on in **System Settings → General → Login Items & Extensions → Quick Look**. Older versions place Extensions elsewhere; search Settings for “Extensions”. [Apple’s settings guide](https://support.apple.com/en-au/guide/mac-help/-mtusr003/mac) describes the current location.
- **“Extension not found” after an update:** hold Option, right-click Finder in the Dock and choose **Relaunch**.
- **Extension absent:** confirm that the installed `BookPeek.app` contains `Contents/PlugIns/EPUBQuickLook.appex`, open the host once, and check the extension toggle. To inspect registration without changing it:
  ```sh
  pluginkit -m -A -D -p com.apple.quicklook.preview | rg BookPeek
  ```
  Use `grep BookPeek` if `rg` is not installed. Multiple copies may point to an old build; keep one persistent installed app and run it again after updating. `pluginkit -m -v -i arytek.BookPeek.QuickLook` shows the selected copy’s path. A `!` prefix means debugger use; `+` means normal enabled use.
- **Package download fails:** ZIPFoundation is public and does not require a GitHub token. Verify internet/proxy access to GitHub, then use Xcode’s **File → Packages → Resolve Package Versions**. Package versions are locked in both the Xcode workspace and `EPUBPreviewCore/Package.resolved`.
- **Switching from an older development signature:** macOS may ask whether the local build can access the extension’s existing app data. Review and allow that prompt if you want to keep using the old container. Until it is answered, the extension can wait before its preview code starts. A paid developer account is not needed for this local build.
- **Signing asks for a team:** use the committed local-signing settings, or the Terminal script. Developer ID export is a separate release workflow.
- **Preview fails or stays blank:** try another DRM-free EPUB and see [Testing](docs/TESTING.md). Error and timing logs use subsystem `arytek.BookPeek`, category `Preview`; file paths are logged privately. Include your macOS/Xcode versions and a redistributable sample when reporting a bug.

## Development

Our app, extension, core, CLI, and tests use Swift 6 language mode. ZIPFoundation uses the language mode declared by its own package.

The standalone `EPUBPreviewCore` package owns parsing, bounded extraction, resource resolution, sanitization, and temporary-file lifetime. The extension handles native loading/error UI, cancellation, and offline WebKit rendering.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcrun swift test --package-path EPUBPreviewCore
```

See [Testing](docs/TESTING.md), [Performance](docs/PERFORMANCE.md), [Roadmap](docs/ROADMAP.md), and [Changelog](CHANGELOG.md) for validation, remaining improvements, and feature priorities.

## Credits and license

[Aryan Nateghnia (Arytek)](https://github.com/arytek) · [ZIPFoundation](https://github.com/weichsel/ZIPFoundation) · MIT. [Third-party licences](EPUBQuickLookHost/Licenses.txt) are included with the app.
