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
            Label("EPUB Quick Look", systemImage: "book.closed")
                .font(.largeTitle)
            Text("Preview books directly in Finder.")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 14) {
                Label("Keep this app in Applications and open it once.", systemImage: "1.circle")
                Label("Enable EPUBQuickLook in your Mac’s Quick Look extension settings.", systemImage: "2.circle")
                Label("Select an EPUB in Finder and press Space.", systemImage: "3.circle")
            }
            Text("You can close this window after setup. Encrypted books must be opened in their authorized reading app.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Link("Installation and troubleshooting", destination: URL(string: "https://github.com/arytek/epub-quicklook-extension#installation")!)
        }
        .padding(28)
        .frame(width: 560, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
