import SwiftUI

@main
struct EPUBQuickLookHostApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label("BookPeek", systemImage: "book.closed")
                .font(.largeTitle)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("BookPeek")
                .accessibilityIdentifier("setup-title")
            Text("EPUB previews for Finder.")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 14) {
                Label("Keep this app in Applications and open it once.", systemImage: "1.circle")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Keep this app in Applications and open it once.")
                Label("Select an EPUB in Finder and press Space.", systemImage: "2.circle")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Select an EPUB in Finder and press Space.")
                    .accessibilityIdentifier("setup-finder-step")
                Label("No preview? Turn on BookPeek in your Mac’s Quick Look extension settings.", systemImage: "3.circle")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("No preview? Turn on BookPeek in your Mac’s Quick Look extension settings.")
            }
            .accessibilityElement(children: .contain)
            Text("You can close this window after setup. Encrypted books must be opened in their authorized reading app.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Link("Installation and troubleshooting", destination: URL(string: "https://github.com/arytek/epub-quicklook-extension#installation")!)
        }
        .accessibilityElement(children: .contain)
        .padding(28)
        .frame(width: 560, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
