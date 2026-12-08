# EPUB Quick-Look Extension

A macOS Quick Look extension that previews `.epub` books right in Finder. Fully compatible and working with the latest version of MacOS (MacOS 15.5).

![screenshot](docs/screenshot.png)

## Features
- View-based Quick Look using WKWebView
- Works with zipped `.epub` and bundle-style `com.apple.ibooks.epub`
- Dark Mode-friendly CSS

## Requirements
- macOS 12+

## Install

> **No published release yet** — the Releases page is currently empty (see [issue #1](https://github.com/arytek/epub-quicklook-extension/issues/1)). A **.dmg** release is planned; until it lands, install by building from source as described below.

1. Build and run **EPUBQuickLookHost** once ([Build from Source](#build-from-source)) — opening the host app once is what registers the Quick Look extension.
2. If needed: System Settings → Privacy & Security → Extensions → **Quick Look** → enable **EPUBQuickLook**.

> Once a **.dmg** appears on [Releases](../../releases): download it, drag **EPUBQuickLookHost.app** to **/Applications**, and open it once.

## Usage
Select an `.epub` in Finder → press **Space**.

## Troubleshooting
- Run:
  ```bash
  pluginkit -m -p com.apple.quicklook.preview | grep -i EPUBQuickLook
  ```
  An entry called "EPUBQuickLook" should be visible with a "+" (enabled) symbol at the front of the line.
  
  If nothing is outputed, try force reloading:
  ```bash
  pluginkit -r
  killall Finder
  killall -u "$USER" QuickLookUIService 2>/dev/null || true
  ```
- Make sure you opened the host app once.
- If preview is blank: ensure network client entitlement is present, then rebuild.

# Build from Source
- Run:
  ```bash 
  git clone https://github.com/arytek/epub-quicklook-extension.git
  ```
  Open `EPUBQuickLookHost.xcodeproj` (it sits in the repository root).
  Run the host app once; build scheme *"EPUBQuickLookHost"*. Then use *"EPUBQuickLook"* build scheme for further testing/development.
- In **Signing & Capabilities**, select your Apple ID personal team so the targets can be code-signed — [@LagaV](https://github.com/LagaV) and [@kyrielie](https://github.com/kyrielie) both installed this way in [issue #1](https://github.com/arytek/epub-quicklook-extension/issues/1).
- The project depends on one external Swift package, [ZIPFoundation](https://github.com/weichsel/ZIPFoundation) (pinned in `EPUBQuickLookHost.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`). If Xcode fails to fetch it (e.g. GitHub authentication errors), [@GwynethLlewelyn](https://github.com/GwynethLlewelyn) shared a workaround in [issue #1](https://github.com/arytek/epub-quicklook-extension/issues/1): `git clone https://github.com/weichsel/ZIPFoundation` and build that project first, then open `EPUBQuickLookHost.xcodeproj` — Xcode will see the dependency already built nearby.

# Credits
[Aryan Nateghnia (Arytek)](https://github.com/arytek)

[ZIPFoundation](https://github.com/weichsel/ZIPFoundation)

# License
MIT

