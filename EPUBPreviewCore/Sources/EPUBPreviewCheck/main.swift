import Foundation
import EPUBPreviewCore

// Local QA only: generated previews never modify or enter the source books.
let paths = CommandLine.arguments.dropFirst()
guard !paths.isEmpty else {
    fputs("Usage: epub-preview-check book.epub [another.epub ...]\n", stderr)
    exit(2)
}
var failed = false
for path in paths {
    let source = URL(fileURLWithPath: path)
    do {
        let start = Date()
        let preview = try EPUBParser().preparePreview(at: source)
        defer { preview.cleanup() }
        let html = try String(contentsOf: preview.indexURL, encoding: .utf8)
        let document = try XMLDocument(xmlString: html, options: [.nodeLoadExternalEntitiesNever])
        let text = try document.nodes(forXPath: "//*[local-name()='main']").first?.stringValue ?? ""
        let images = try document.nodes(forXPath: "//*[local-name()='img']/@src")
        let localImages = images.compactMap { $0.stringValue }.filter { $0.hasPrefix("file:") }
        let missing = localImages.filter { URL(string: $0).map { !FileManager.default.fileExists(atPath: $0.path) } ?? true }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, missing.isEmpty else {
            throw EPUBParseError.malformedChapter
        }
        print("PASS \(source.lastPathComponent): \(preview.chapterCount) chapters, \(text.count) text characters, \(images.count) images, \(String(format: "%.2f", Date().timeIntervalSince(start)))s")
    } catch {
        failed = true
        print("FAIL \(source.lastPathComponent): \(error.localizedDescription)")
    }
}
exit(failed ? 1 : 0)
