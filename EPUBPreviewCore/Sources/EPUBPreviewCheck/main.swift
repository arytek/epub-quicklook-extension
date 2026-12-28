import Foundation
import Darwin
import EPUBPreviewCore

struct CheckResult: Encodable {
    let book: String
    let sample: Int
    let chapters: Int?
    let unreadableChapters: Int?
    let textCharacters: Int?
    let imageReferences: Int?
    let metrics: PreviewMetrics?
    let verificationSeconds: TimeInterval?
    let preparationProcessPeakResidentBytes: Int?
    // macOS reports bytes; this is the whole process high-water mark, not a per-book delta.
    let processPeakResidentBytes: Int?
    let error: String?
}

func peakResidentBytes() -> Int? {
    var usage = rusage()
    return getrusage(RUSAGE_SELF, &usage) == 0 ? Int(usage.ru_maxrss) : nil
}

func usage(_ error: String? = nil) -> Never {
    let message = (error.map { $0 + "\n" } ?? "") + "Usage: epub-preview-check [--json] [--anonymous] [--repeat 1...100] [--] book.epub [...]\n"
    FileHandle.standardError.write(Data(message.utf8))
    exit(error == nil ? 0 : 2)
}

var arguments = Array(CommandLine.arguments.dropFirst())
var json = false
var anonymous = false
var repeats = 1
var paths: [String] = []
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "--json": json = true
    case "--anonymous": anonymous = true
    case "--repeat":
        guard !arguments.isEmpty, let value = Int(arguments.removeFirst()), (1...100).contains(value) else {
            usage("--repeat must be between 1 and 100.")
        }
        repeats = value
    case "--help", "-h": usage()
    case "--": paths.append(contentsOf: arguments); arguments.removeAll()
    default:
        guard !argument.hasPrefix("-") else { usage("Unknown option: \(argument)") }
        paths.append(argument)
    }
}
guard !paths.isEmpty else { usage("Supply at least one EPUB file or directory.") }

var results: [CheckResult] = []
for (index, path) in paths.enumerated() {
    let source = URL(fileURLWithPath: path)
    let label = anonymous ? "book-\(index + 1)" : source.lastPathComponent
    for sample in 1...repeats {
        do {
            let preview = try EPUBParser().preparePreview(at: source)
            defer { preview.cleanup() }
            let preparationPeak = peakResidentBytes()
            let start = ProcessInfo.processInfo.systemUptime
            let html = try String(contentsOf: preview.indexURL, encoding: .utf8)
            let document = try XMLDocument(xmlString: html, options: [.nodeLoadExternalEntitiesNever])
            let text = try document.nodes(forXPath: "//*[local-name()='main']").first?.stringValue ?? ""
            let images = try document.nodes(forXPath: "//*[local-name()='img']/@src | //*[local-name()='image']/@*[local-name()='href']")
            let localImages = images.compactMap { $0.stringValue }.filter { $0.hasPrefix("file:") }
            let missing = localImages.filter { URL(string: $0).map { !FileManager.default.fileExists(atPath: $0.path) } ?? true }
            let hasText = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasReadableContent = try hasText || !images.isEmpty || !document.nodes(forXPath:
                "//*[local-name()='main']//*[local-name()='svg']//*[local-name()='path' or local-name()='rect' or local-name()='circle' or local-name()='ellipse' or local-name()='line' or local-name()='polyline' or local-name()='polygon']").isEmpty
            guard hasReadableContent, missing.isEmpty else {
                throw EPUBParseError.malformedChapter
            }
            let verification = ProcessInfo.processInfo.systemUptime - start
            let peak = peakResidentBytes()
            results.append(CheckResult(book: label, sample: sample, chapters: preview.chapterCount, unreadableChapters: preview.unreadableChapterCount,
                textCharacters: text.count, imageReferences: images.count, metrics: preview.metrics,
                verificationSeconds: verification, preparationProcessPeakResidentBytes: preparationPeak,
                processPeakResidentBytes: peak, error: nil))
            if !json {
                let unreadable = preview.unreadableChapterCount == 0 ? "" : " (\(preview.unreadableChapterCount) unreadable)"
                print("PASS \(label): \(preview.chapterCount) chapters\(unreadable), \(text.count) text characters, \(images.count) image references, \(String(format: "%.3f", preview.metrics.totalSeconds))s preparation")
            }
        } catch {
            // Anonymous reports never include Foundation's path-bearing error messages.
            let message = anonymous ? ((error as? EPUBParseError)?.localizedDescription
                ?? "Preparation failed (\((error as NSError).domain), \((error as NSError).code)).") : error.localizedDescription
            results.append(CheckResult(book: label, sample: sample, chapters: nil, unreadableChapters: nil, textCharacters: nil,
                imageReferences: nil, metrics: nil, verificationSeconds: nil, preparationProcessPeakResidentBytes: nil,
                processPeakResidentBytes: nil, error: message))
            if !json { print("FAIL \(label): \(message)") }
        }
    }
}
if json {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    do {
        let data = try encoder.encode(results)
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data("\n".utf8))
    } catch { usage("Could not encode results.") }
}
exit(results.contains { $0.error != nil } ? 1 : 0)
