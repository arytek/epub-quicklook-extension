import XCTest
import Foundation
import ZIPFoundation
@testable import EPUBPreviewCore

final class EPUBPreviewCoreTests: XCTestCase {
    private var scratch: URL!
    private var book: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("EPUBPreviewCoreTests-\(UUID())", isDirectory: true)
        book = scratch.appendingPathComponent("book", isDirectory: true)
        try FileManager.default.createDirectory(at: book, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: scratch)
    }

    private func write(_ relative: String, _ text: String) throws {
        let url = book.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func makeBook(_ chapters: [(String, String)] = [("Text/one.xhtml", "<p>Chapter one</p>")]) throws {
        try write("META-INF/container.xml", "<container><rootfiles><rootfile full-path='OPS/book.opf' media-type='application/oebps-package+xml'/></rootfiles></container>")
        var items = ""
        var spine = ""
        for (index, chapter) in chapters.enumerated() {
            try write("OPS/" + chapter.0, "<html xmlns='http://www.w3.org/1999/xhtml'><head><title>Fixture</title></head><body>\(chapter.1)</body></html>")
            let href = chapter.0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!
            items += "<item id='i\(index)' href='\(href)' media-type='application/xhtml+xml'/>"
            spine += "<itemref idref='i\(index)'/>"
        }
        try write("OPS/book.opf", "<package><manifest>\(items)</manifest><spine>\(spine)</spine></package>")
    }

    private func prepared(_ parser: EPUBParser = EPUBParser(), source: URL? = nil) throws -> PreparedPreview {
        let result = try parser.preparePreview(at: source ?? book, temporaryParent: scratch.appendingPathComponent("previews"))
        return result
    }

    private func rendered() throws -> String {
        let preview = try prepared()
        defer { preview.cleanup() }
        return try String(contentsOf: preview.indexURL, encoding: .utf8)
    }

    private func nodes(_ html: String, _ xpath: String) throws -> [XMLNode] {
        try XMLDocument(xmlString: html, options: [.nodeLoadExternalEntitiesNever]).nodes(forXPath: xpath)
    }

    func testNestedChapterImagesAndSingleQuotedAttributes() throws {
        try makeBook([("Text/one.xhtml", "<img src='../Images/cover.png' alt='Cover'/><p>Text</p>")])
        try write("OPS/Images/cover.png", "image fixture")
        let preview = try prepared()
        defer { preview.cleanup() }
        let html = try String(contentsOf: preview.indexURL, encoding: .utf8)
        let source = try XCTUnwrap(nodes(html, "//*[local-name()='img']/@src").first?.stringValue)
        let url = try XCTUnwrap(URL(string: source))
        XCTAssertTrue(url.path.hasSuffix("/book/OPS/Images/cover.png"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try nodes(html, "//*[local-name()='img']/@alt").first?.stringValue, "Cover")
    }

    func testEncodedAndUnicodeChapterNames() throws {
        try makeBook([("Text/chapter one 📚.xhtml", "<p>Unicode chapter</p>")])
        XCTAssertTrue(try rendered().contains("Unicode chapter"))
    }

    func testUnicodeDoesNotCorruptFollowingAttributes() throws {
        try makeBook([("Text/one.xhtml", "<img src='https://example.invalid/📚.png' alt='Remote'/><img src='../Images/local.png' alt='Local'/>")])
        try write("OPS/Images/local.png", "image fixture")
        let html = try rendered()
        XCTAssertEqual(try nodes(html, "//*[local-name()='img']").count, 2)
        XCTAssertEqual(try nodes(html, "//*[local-name()='img']/@src").count, 1)
        XCTAssertEqual(try nodes(html, "//*[local-name()='img']/@alt").map(\.stringValue), ["Remote", "Local"])
    }

    func testCrossChapterFootnotesAndDuplicateIDs() throws {
        try makeBook([
            ("Text/one.xhtml", "<p id='note'>First</p><a href='two.xhtml#note'>Footnote</a><a href='#note'>Back</a>"),
            ("Text/two.xhtml", "<p id='note'>Second</p><a href='one.xhtml'>Return</a>")
        ])
        let html = try rendered()
        let ids = try nodes(html, "//*[@id]/@id").compactMap(\.stringValue)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(try nodes(html, "//*[local-name()='main']//*[local-name()='a']/@href").compactMap(\.stringValue), ["#ch1-a0", "#ch0-a0", "#ch0"])
    }

    func testPercentEncodedUnicodeAndLiteralPercentFootnotes() throws {
        try makeBook([("Text/one.xhtml", "<p id='café'>Unicode target</p><p id='note%20'>Percent target</p><a href='#caf%C3%A9'>Unicode</a><a href='#note%2520'>Percent</a>")])
        XCTAssertEqual(try nodes(rendered(), "//*[local-name()='main']//*[local-name()='a']/@href").compactMap(\.stringValue), ["#ch0-a0", "#ch0-a1"])
    }

    func testMalformedClosingBodyDoesNotCrash() throws {
        try makeBook()
        try write("OPS/Text/one.xhtml", "<html></body><body><p>Recovered text</p></html>")
        let html = try rendered()
        XCTAssertTrue(html.contains("Recovered text"))
    }

    func testActiveContentAndRemoteReferencesAreRemoved() throws {
        try makeBook([("Text/one.xhtml", """
        <p onclick='alert(1)' style='background:url(https://example.invalid/a)' id='safe'>Safe text</p>
        <script>alert(1)</script><iframe src='https://example.invalid/frame'/>
        <img src='//example.invalid/tracker' onerror='alert(1)' alt='Blocked'/>
        <a href='javascript:alert(1)'>Bad link</a><a href='https://example.invalid/'>External</a>
        <svg xmlns='http://www.w3.org/2000/svg'><script>alert(1)</script><use href='file:///etc/passwd'/></svg>
        """)])
        let html = try rendered()
        XCTAssertTrue(html.contains("Safe text"))
        XCTAssertTrue(try nodes(html, "//*[local-name()='script' or local-name()='iframe']").isEmpty)
        XCTAssertTrue(try nodes(html, "//*[@onclick or @onerror or @style]").isEmpty)
        XCTAssertTrue(try nodes(html, "//*[local-name()='main']//*[local-name()='a']/@href").isEmpty)
        XCTAssertTrue(try nodes(html, "//*[local-name()='img']/@src").isEmpty)
        XCTAssertTrue(html.contains("script-src 'none'"))
        XCTAssertTrue(html.contains("connect-src 'none'"))
    }

    func testMissingImageKeepsAlternativeText() throws {
        try makeBook([("Text/one.xhtml", "<img src='missing.png' alt='Description'/><p>Readable</p>")])
        let html = try rendered()
        XCTAssertEqual(try nodes(html, "//*[local-name()='img']/@alt").first?.stringValue, "Description")
        XCTAssertTrue(try nodes(html, "//*[local-name()='img']/@src").isEmpty)
    }

    func testManifestTraversalIsRejected() throws {
        try makeBook()
        try "Outside fixture".write(to: scratch.appendingPathComponent("outside.xhtml"), atomically: true, encoding: .utf8)
        try write("OPS/book.opf", "<package><manifest><item id='x' href='../../outside.xhtml'/></manifest><spine><itemref idref='x'/></spine></package>")
        XCTAssertThrowsError(try prepared()) { XCTAssertEqual($0 as? EPUBParseError, .unsafePath) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: scratch.appendingPathComponent("previews").path), [])
    }

    func testContainerTraversalIsRejected() throws {
        try makeBook()
        try write("META-INF/container.xml", "<container><rootfiles><rootfile full-path='../outside.opf'/></rootfiles></container>")
        XCTAssertThrowsError(try prepared()) { XCTAssertEqual($0 as? EPUBParseError, .unsafePath, String(describing: $0)) }
    }

    func testPathContainmentUsesComponents() throws {
        let resolver = ResourceResolver(root: book)
        XCTAssertThrowsError(try resolver.contained(scratch.appendingPathComponent("book-extra/chapter.xhtml")))
        XCTAssertThrowsError(try resolver.resolve("%2E%2E/elsewhere.xhtml", relativeTo: book.appendingPathComponent("chapter.xhtml")))
    }

    func testDirectorySymlinkIsRejected() throws {
        try makeBook()
        try FileManager.default.createSymbolicLink(at: book.appendingPathComponent("link"), withDestinationURL: scratch)
        XCTAssertThrowsError(try prepared()) { XCTAssertEqual($0 as? EPUBParseError, .unsafePath) }
    }

    func testEntityDeclarationsAreRejectedIncludingUTF16() throws {
        try makeBook()
        let xml = "<!DOCTYPE package [<!ENTITY payload SYSTEM 'file:///etc/passwd'>]><package>&payload;</package>"
        for encoding in [String.Encoding.utf8, .utf16, .utf32, .utf16LittleEndian, .utf16BigEndian,
                         .utf32LittleEndian, .utf32BigEndian, .isoLatin1] {
            try XCTUnwrap(xml.data(using: encoding)).write(to: book.appendingPathComponent("OPS/book.opf"))
            XCTAssertThrowsError(try prepared()) { XCTAssertEqual($0 as? EPUBParseError, .malformedPackage) }
        }
    }

    func testEntityScanPreservesUTF16TextWithASCIILikeBytes() throws {
        try makeBook()
        let xml = "<?xml version='1.0' encoding='UTF-16BE'?><html><body><p>ļ!ENTITY harmless text</p></body></html>"
        try XCTUnwrap(xml.data(using: .utf16BigEndian)).write(to: book.appendingPathComponent("OPS/Text/one.xhtml"))
        XCTAssertTrue(try rendered().contains("ļ!ENTITY harmless text"))
    }

    func testZippedEPUBAndCleanup() throws {
        try makeBook()
        let zip = scratch.appendingPathComponent("fixture.epub")
        try FileManager.default.zipItem(at: book, to: zip, shouldKeepParent: false)
        let preview = try prepared(source: zip)
        XCTAssertEqual(preview.chapterCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: preview.indexURL.path))
        preview.cleanup()
        preview.cleanup()
        XCTAssertFalse(FileManager.default.fileExists(atPath: preview.workspaceURL.path))
    }

    func testDamagedZIPIsRejected() throws {
        let zip = scratch.appendingPathComponent("damaged.epub")
        try Data("not a ZIP archive".utf8).write(to: zip)
        XCTAssertThrowsError(try prepared(source: zip)) { XCTAssertEqual($0 as? EPUBParseError, .invalidArchive) }
    }

    func testCRCFailureIsRejected() throws {
        try makeBook([("Text/one.xhtml", "<p>UniqueChecksumFixture</p>")])
        let zip = scratch.appendingPathComponent("checksum.epub")
        try FileManager.default.zipItem(at: book, to: zip, shouldKeepParent: false, compressionMethod: .none)
        var data = try Data(contentsOf: zip)
        let range = try XCTUnwrap(data.range(of: Data("UniqueChecksumFixture".utf8)))
        data[range.lowerBound] = 88
        try data.write(to: zip)
        XCTAssertThrowsError(try prepared(source: zip)) { XCTAssertEqual($0 as? EPUBParseError, .invalidArchive) }
    }

    func testMissingContainerUsesDeterministicOPFFallback() throws {
        try makeBook()
        try FileManager.default.removeItem(at: book.appendingPathComponent("META-INF/container.xml"))
        XCTAssertTrue(try rendered().contains("Chapter one"))
    }

    func testMultipleRootfilesSkipMissingPackage() throws {
        try makeBook()
        try write("META-INF/container.xml", "<container><rootfiles><rootfile full-path='missing.opf'/><rootfile full-path='OPS/book.opf'/></rootfiles></container>")
        XCTAssertTrue(try rendered().contains("Chapter one"))
    }

    func testMissingSpineReferenceIsRejected() throws {
        try makeBook()
        try write("OPS/book.opf", "<package><manifest/><spine><itemref idref='missing'/></spine></package>")
        XCTAssertThrowsError(try prepared()) { XCTAssertEqual($0 as? EPUBParseError, .malformedPackage) }
    }

    func testUnlistedSpineEntryIsSkipped() throws {
        try makeBook()
        let url = book.appendingPathComponent("OPS/book.opf")
        let opf = try String(contentsOf: url, encoding: .utf8)
        try opf.replacingOccurrences(of: "<spine>", with: "<spine><itemref idref='missing'/><itemref/>").write(to: url, atomically: true, encoding: .utf8)
        let preview = try prepared()
        defer { preview.cleanup() }
        XCTAssertEqual(preview.chapterCount, 1)
        XCTAssertTrue(try String(contentsOf: preview.indexURL, encoding: .utf8).contains("Chapter one"))
    }

    func testDamagedChaptersShowANoteAndKeepTheRest() throws {
        let deep = String(repeating: "<div>", count: 260) + "<p id='lost'>Deep fixture</p>" + String(repeating: "</div>", count: 260)
        let damage: [(String, () throws -> Void)] = [
            ("missing", { try FileManager.default.removeItem(at: self.book.appendingPathComponent("OPS/Text/two.xhtml")) }),
            ("entities", { try self.write("OPS/Text/two.xhtml", "<!DOCTYPE html [<!ENTITY x SYSTEM 'file:///etc/passwd'>]><html><body><p id='lost'>&x;</p></body></html>") }),
            ("deep", { try self.write("OPS/Text/two.xhtml", "<html><body>\(deep)</body></html>") })
        ]
        for (name, apply) in damage {
            try makeBook([("Text/one.xhtml", "<p>First fixture</p><a href='two.xhtml'>Next</a><a href='two.xhtml#lost'>Lost</a>"),
                          ("Text/two.xhtml", "<p>Second fixture</p>"), ("Text/three.xhtml", "<p>Third fixture</p>")])
            try apply()
            let preview = try prepared()
            defer { preview.cleanup() }
            let html = try String(contentsOf: preview.indexURL, encoding: .utf8)
            XCTAssertEqual(preview.chapterCount, 3, name)
            XCTAssertEqual(preview.unreadableChapterCount, 1, name)
            let sections = try nodes(html, "//*[local-name()='section']").map { $0.stringValue ?? "" }
            XCTAssertEqual(sections.count, 3, name)
            XCTAssertTrue(sections[0].contains("First fixture") && sections[2].contains("Third fixture"), name)
            XCTAssertEqual(sections[1], "This chapter is missing or damaged and can’t be shown.", name)
            // The chapter link reaches the note; a link inside the lost chapter goes nowhere.
            XCTAssertEqual(try nodes(html, "//*[local-name()='section']//*[local-name()='a']/@href").compactMap(\.stringValue), ["#ch1"], name)
        }
    }

    func testBookWithOnlyDamagedChaptersFails() throws {
        try makeBook([("Text/one.xhtml", "<p>One</p>"), ("Text/two.xhtml", "<p>Two</p>")])
        try FileManager.default.removeItem(at: book.appendingPathComponent("OPS/Text"))
        XCTAssertThrowsError(try prepared()) { XCTAssertEqual($0 as? EPUBParseError, .malformedChapter) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: scratch.appendingPathComponent("previews").path), [])
    }

    func testDamagedChapterDoesNotHideUnsafeOrEncryptedOnes() throws {
        try makeBook([("Text/one.xhtml", "<p>One</p>"), ("Text/two.xhtml", "<p>Two</p>")])
        try FileManager.default.removeItem(at: book.appendingPathComponent("OPS/Text/one.xhtml"))
        XCTAssertThrowsError(try prepared(EPUBParser(limits: PreviewLimits(maximumChapterBytes: 10)))) { XCTAssertEqual($0 as? EPUBParseError, .tooLarge) }
        try write("META-INF/encryption.xml", "<encryption><EncryptedData><CipherData><CipherReference URI='OPS/Text/two.xhtml'/></CipherData></EncryptedData></encryption>")
        XCTAssertThrowsError(try prepared()) { XCTAssertEqual($0 as? EPUBParseError, .encrypted) }
        try write("OPS/book.opf", "<package><manifest><item id='a' href='Text/one.xhtml'/><item id='b' href='../../outside.xhtml'/></manifest><spine><itemref idref='a'/><itemref idref='b'/></spine></package>")
        XCTAssertThrowsError(try prepared()) { XCTAssertEqual($0 as? EPUBParseError, .unsafePath) }
    }

    func testEncryptedChaptersAreReported() throws {
        try makeBook()
        try write("META-INF/encryption.xml", "<encryption><EncryptedData><CipherData><CipherReference URI='OPS/Text/one.xhtml'/></CipherData></EncryptedData></encryption>")
        XCTAssertThrowsError(try prepared()) { XCTAssertEqual($0 as? EPUBParseError, .encrypted) }
    }

    func testEntryExpandedChapterAndHTMLLimits() throws {
        try makeBook()
        let limits = [PreviewLimits(maximumEntries: 1), PreviewLimits(maximumExpandedBytes: 10),
                      PreviewLimits(maximumChapterBytes: 10), PreviewLimits(maximumHTMLBytes: 10)]
        for limit in limits {
            XCTAssertThrowsError(try prepared(EPUBParser(limits: limit))) { XCTAssertEqual($0 as? EPUBParseError, .tooLarge) }
        }
    }

    func testTimeoutAndCancellation() async throws {
        try makeBook()
        XCTAssertThrowsError(try prepared(EPUBParser(limits: PreviewLimits(preparationTimeout: 0)))) {
            XCTAssertEqual($0 as? EPUBParseError, .timedOut)
        }
        let source = book!
        let parent = scratch.appendingPathComponent("cancelled")
        let task = Task.detached {
            while !Task.isCancelled { await Task.yield() }
            return try EPUBParser().preparePreview(at: source, temporaryParent: parent)
        }
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled preparation succeeded") }
        catch { XCTAssertTrue(error is CancellationError) }
    }

    func testGeneratedIndexDoesNotOverwriteBookResource() throws {
        try makeBook()
        try write("ql_index.html", "Original book resource")
        let preview = try prepared()
        defer { preview.cleanup() }
        let original = preview.workspaceURL.appendingPathComponent("book/ql_index.html")
        XCTAssertEqual(try String(contentsOf: original), "Original book resource")
        XCTAssertNotEqual(original, preview.indexURL)
    }

    func testWorkspaceCleanupOnDeallocation() throws {
        try makeBook()
        var path: URL!
        do {
            let preview = try prepared()
            path = preview.workspaceURL
            XCTAssertTrue(FileManager.default.fileExists(atPath: path.path))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
    }

    func testRTLAndSVGFragmentReferences() throws {
        try makeBook([("Text/one.xhtml", "<div dir='rtl' lang='ar'><p>RTL fixture</p></div><svg xmlns='http://www.w3.org/2000/svg'><defs><path id='shape' d='M0 0L5 5'/></defs><use href='#shape'/></svg>")])
        let html = try rendered()
        XCTAssertEqual(try nodes(html, "//*[local-name()='div']/@dir").first?.stringValue, "rtl")
        XCTAssertEqual(try nodes(html, "//*[local-name()='use']/@href").first?.stringValue, "#ch0-a0")
    }

    func testHTMLRootLanguageAndDirectionInheritance() throws {
        try makeBook()
        for (bodyAttributes, direction, language) in [("", "rtl", "ar"), ("dir='ltr' xml:lang='he'", "ltr", "he")] {
            try write("OPS/Text/one.xhtml", "<html xmlns='http://www.w3.org/1999/xhtml' dir='rtl' lang='ar'><body \(bodyAttributes)><p>Language fixture</p></body></html>")
            let html = try rendered()
            XCTAssertEqual(try nodes(html, "//*[local-name()='section']/@dir").first?.stringValue, direction)
            XCTAssertEqual(try nodes(html, "//*[local-name()='section']/@lang").first?.stringValue, language)
        }
    }

    func testRootRelativeImagesResolveInsideBook() throws {
        try makeBook([("Text/one.xhtml", "<img src='/OPS/Images/cover.png' alt='Root-relative'/>")])
        try write("OPS/Images/cover.png", "fixture")
        let html = try rendered()
        XCTAssertTrue(try nodes(html, "//*[local-name()='img']/@src").first?.stringValue?.hasSuffix("/book/OPS/Images/cover.png") == true)
    }

    func testArchiveTraversalAndSymlinksAreRejected() throws {
        for (name, type) in [("../outside.xhtml", Entry.EntryType.file), ("link", Entry.EntryType.symlink)] {
            let zip = scratch.appendingPathComponent("unsafe-\(UUID()).epub")
            let archive = try Archive(url: zip, accessMode: .create)
            let data = Data("outside".utf8)
            try archive.addEntry(with: name, type: type, uncompressedSize: Int64(data.count)) { position, size in
                data.subdata(in: Int(position)..<min(Int(position) + size, data.count))
            }
            XCTAssertThrowsError(try prepared(source: zip)) { XCTAssertEqual($0 as? EPUBParseError, .unsafePath) }
        }
    }

    func testAbandonedCleanupPreservesLiveWorkspace() throws {
        let parent = scratch.appendingPathComponent("leases")
        let live = try PreviewWorkspace(parent: parent)
        let stale = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: true)
        try Data().write(to: stale.appendingPathComponent(".lease"))
        let old = Date().addingTimeInterval(-172_800)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: stale.path)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: live.url.path)
        let fresh = try PreviewWorkspace(parent: parent)
        defer { live.cleanup(); fresh.cleanup() }
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: live.url.path))
    }

    func testExternalBookCorpusWhenProvided() throws {
        guard let path = ProcessInfo.processInfo.environment["EPUB_TEST_BOOKS_DIRECTORY"] else {
            throw XCTSkip("Set EPUB_TEST_BOOKS_DIRECTORY to test private, uncommitted EPUBs.")
        }
        let sources = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "epub" }
        XCTAssertFalse(sources.isEmpty)
        for source in sources {
            let preview = try prepared(source: source)
            defer { preview.cleanup() }
            let html = try String(contentsOf: preview.indexURL, encoding: .utf8)
            XCTAssertGreaterThan(preview.chapterCount, 0)
            let text = try nodes(html, "//*[local-name()='main']").first?.stringValue ?? ""
            XCTAssertGreaterThan(text.count, 100)
            for reference in try nodes(html, "//*[local-name()='img']/@src").compactMap(\.stringValue) where reference.hasPrefix("file:") {
                let url = try XCTUnwrap(URL(string: reference))
                XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            }
        }
    }

    private struct CorpusEntry: Decodable {
        let name: String
        let chapters: Int
        let text: [String]
        let images: Int
    }

    func testAuthoredCorpusAsDirectoriesAndZIPs() throws {
        let fixtures = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
        let entries = try JSONDecoder().decode([CorpusEntry].self, from: Data(contentsOf: fixtures.appendingPathComponent("catalog.json")))
        XCTAssertEqual(entries.count, 7)
        for entry in entries {
            let directory = fixtures.appendingPathComponent(entry.name)
            let archive = scratch.appendingPathComponent(entry.name + ".epub")
            try FileManager.default.zipItem(at: directory, to: archive, shouldKeepParent: false)
            for source in [directory, archive] {
                let preview = try prepared(source: source)
                defer { preview.cleanup() }
                let html = try String(contentsOf: preview.indexURL, encoding: .utf8)
                let content = try nodes(html, "//*[local-name()='main']").first?.stringValue ?? ""
                XCTAssertEqual(preview.chapterCount, entry.chapters, entry.name)
                for expected in entry.text { XCTAssertTrue(content.contains(expected), "\(entry.name): \(expected)") }
                XCTAssertEqual(try nodes(html, "//*[local-name()='main']//*[local-name()='img']").count, entry.images, entry.name)
                let references = try nodes(html, "//*[local-name()='a']/@href").compactMap(\.stringValue)
                let ids = Set(try nodes(html, "//*[@id]/@id").compactMap(\.stringValue))
                for reference in references { XCTAssertTrue(ids.contains(String(reference.dropFirst())), entry.name) }
                XCTAssertTrue(try nodes(html, "//*[local-name()='script' or local-name()='style' and not(parent::head)]").isEmpty)
            }
        }
    }

    func testStandaloneSVGIsSanitizedAndOriginalFilesAreUntouched() throws {
        let fixtures = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
        let source = fixtures.appendingPathComponent("svg-assets")
        let originalURL = source.appendingPathComponent("OPS/Images/cover.svg")
        let original = try Data(contentsOf: originalURL)
        // Also exercise the public renderer API directly against read-only source files.
        let parser = EPUBParser()
        let package = try parser.parsePackage(at: source)
        let html = try parser.buildSingleHTML(from: package).html
        let reference = try XCTUnwrap(nodes(html, "//*[local-name()='img']/@src").first?.stringValue)
        XCTAssertTrue(reference.hasPrefix("data:image/svg+xml;base64,"))
        let encoded = try XCTUnwrap(reference.split(separator: ",", maxSplits: 1).last)
        let data = try XCTUnwrap(Data(base64Encoded: String(encoded)))
        let svg = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        XCTAssertTrue(try svg.nodes(forXPath: "//*[local-name()='script' or local-name()='style' or local-name()='foreignObject']").isEmpty)
        XCTAssertEqual(try svg.nodes(forXPath: "//*[local-name()='rect']/@fill").compactMap(\.stringValue), ["url(#paint)"])
        XCTAssertEqual(try svg.nodes(forXPath: "//*[local-name()='use']/@*[local-name()='href']").first?.stringValue, "#shape")
        XCTAssertTrue(try svg.nodes(forXPath: "//*[local-name()='image']/@*[local-name()='href']").first?.stringValue?.hasPrefix("data:image/png;base64,") == true)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("127.0.0.1"))
        XCTAssertEqual(try Data(contentsOf: originalURL), original)
    }

    func testSVGAssetCyclesAndFragments() throws {
        try makeBook([("Text/one.xhtml", "<p>Cycle fixture</p><img src='../Images/a.svg#view'/><img src='../Images/a.svg'/>")])
        try write("OPS/Images/a.svg", "<svg xmlns='http://www.w3.org/2000/svg'><view id='view' viewBox='0 0 10 10'/><image href='b.svg'/><text>A</text></svg>")
        try write("OPS/Images/b.svg", "<svg xmlns='http://www.w3.org/2000/svg'><image href='a.svg'/><text>B</text></svg>")
        let html = try rendered()
        let sources = try nodes(html, "//*[local-name()='img']/@src").compactMap(\.stringValue)
        XCTAssertEqual(sources.count, 2)
        XCTAssertTrue(sources[0].hasSuffix("#view"))
        XCTAssertEqual(String(sources[0].dropLast(5)), sources[1])
        XCTAssertLessThan(html.utf8.count, 10_000)
    }

    func testMalformedOrEntityBearingSVGKeepsAlternativeText() throws {
        try makeBook([("Text/one.xhtml", "<p>Readable text</p><img src='../Images/bad.svg' alt='Unreadable drawing'/>")])
        for svg in ["<svg><broken>", "<!DOCTYPE svg [<!ENTITY x SYSTEM 'file:///etc/passwd'>]><svg xmlns='http://www.w3.org/2000/svg'><text>&x;</text></svg>"] {
            try write("OPS/Images/bad.svg", svg)
            let html = try rendered()
            XCTAssertTrue(html.contains("Readable text"))
            XCTAssertEqual(try nodes(html, "//*[local-name()='img']/@alt").first?.stringValue, "Unreadable drawing")
            XCTAssertTrue(try nodes(html, "//*[local-name()='img']/@src").isEmpty)
        }
    }

    func testInlineSVGExpansionIsBounded() throws {
        try makeBook([("Text/one.xhtml", String(repeating: "<img src='../Images/a.svg'/>", count: 20))])
        try write("OPS/Images/a.svg", "<svg xmlns='http://www.w3.org/2000/svg'><text>\(String(repeating: "Drawing ", count: 500))</text></svg>")
        XCTAssertThrowsError(try prepared(EPUBParser(limits: PreviewLimits(maximumHTMLBytes: 20_000)))) {
            XCTAssertEqual($0 as? EPUBParseError, .tooLarge)
        }
    }

    func testDeterministicURITraversalMutationCorpus() throws {
        let resolver = ResourceResolver(root: book)
        let source = book.appendingPathComponent("OPS/Text/chapter.xhtml")
        let parts = ["..", "%2e%2e", "%2E.", ".%2e", "%252e%252e", "..%2f", "%2e%2e%2f", "safe", "📚"]
        for a in parts {
            for b in parts {
                for c in parts {
                    let reference = "\(a)/\(b)/\(c)/target.xhtml#note"
                    do {
                        let url = try resolver.resolve(reference, relativeTo: source)
                        XCTAssertTrue(url.isFileURL)
                        XCTAssertTrue(url.standardizedFileURL.pathComponents.starts(with: resolver.root.pathComponents), reference)
                        XCTAssertFalse(url.path.contains("\0"), reference)
                    } catch { XCTAssertEqual(error as? EPUBParseError, .unsafePath, reference) }
                }
            }
        }
        for reference in ["file:///etc/passwd", "https://example.invalid/book", "//example.invalid/image", "../../../outside.xhtml", "%00.xhtml", "..\\outside.xhtml"] {
            XCTAssertThrowsError(try resolver.resolve(reference, relativeTo: source), reference)
        }
    }

    func testZIPCanonicalPathCollisionsAreRejected() throws {
        for paths in [["same.xhtml", "./same.xhtml"], ["nested/../same.xhtml", "same.xhtml"]] {
            let zip = scratch.appendingPathComponent("collision-\(UUID()).epub")
            let archive = try Archive(url: zip, accessMode: .create)
            for path in paths {
                let data = Data("fixture".utf8)
                try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { position, size in
                    data.subdata(in: Int(position)..<min(Int(position) + size, data.count))
                }
            }
            XCTAssertThrowsError(try prepared(source: zip)) { XCTAssertEqual($0 as? EPUBParseError, .invalidArchive) }
        }
    }

    func testDeepMarkupIsBounded() throws {
        try makeBook([("Text/one.xhtml", String(repeating: "<div>", count: 260) + "Deep fixture" + String(repeating: "</div>", count: 260))])
        XCTAssertThrowsError(try prepared())
    }

    private func addPackageInformation(_ metadata: String = "", items: String = "", spineAttributes: String = "") throws {
        let url = book.appendingPathComponent("OPS/book.opf")
        var opf = try String(contentsOf: url, encoding: .utf8)
        opf = opf.replacingOccurrences(of: "<manifest>", with: "<metadata xmlns:dc='http://purl.org/dc/elements/1.1/'>\(metadata)</metadata><manifest>\(items)")
        opf = opf.replacingOccurrences(of: "<spine>", with: "<spine \(spineAttributes)>")
        try opf.write(to: url, atomically: true, encoding: .utf8)
    }

    func testBookMetadataEscapingOrderingAndFallback() throws {
        try makeBook()
        try addPackageInformation("<dc:title> A &amp; B &lt;script&gt; </dc:title><dc:title>Subtitle</dc:title><dc:creator>First</dc:creator><dc:creator>Second</dc:creator><dc:language>ar</dc:language><dc:language>en</dc:language>")
        let package = try EPUBParser().parsePackage(at: book)
        XCTAssertEqual(package.metadata.title, "A & B <script>")
        XCTAssertEqual(package.metadata.creators, ["First", "Second"])
        XCTAssertEqual(package.metadata.languages, ["ar", "en"])
        let html = try rendered()
        XCTAssertEqual(try nodes(html, "//header//h1").first?.stringValue, "A & B <script>")
        XCTAssertTrue(try nodes(html, "//script").isEmpty)
        try makeBook()
        XCTAssertEqual(try nodes(rendered(), "//header//h1").first?.stringValue, "Untitled book")
    }

    func testEPUBCoverConventionsAndSafeFallback() throws {
        let fixtures = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
        let pixel = try Data(contentsOf: fixtures.appendingPathComponent("image-only/pixel.png"))
        for modern in [false, true] {
            try makeBook()
            try pixel.write(to: book.appendingPathComponent("OPS/cover.png"))
            try addPackageInformation("<meta name='cover' content='legacy'/>", items:
                "<item id='legacy' href='cover.png' media-type='image/png'/><item id='modern' href='cover.svg' media-type='image/svg+xml' properties='other cover-image' />")
            if modern { try write("OPS/cover.svg", "<svg xmlns='http://www.w3.org/2000/svg'><script>bad()</script><text>Safe cover</text></svg>") }
            let html = try rendered()
            let src = try XCTUnwrap(nodes(html, "//header//img/@src").first?.stringValue)
            XCTAssertEqual(src.hasPrefix("data:image/svg+xml;base64,"), modern)
            if modern {
                let svg = try XCTUnwrap(Data(base64Encoded: String(src.split(separator: ",").last!)))
                XCTAssertFalse(String(decoding: svg, as: UTF8.self).contains("script"))
            }
        }
        try makeBook()
        try addPackageInformation(items: "<item id='outside' href='../../outside.png' media-type='image/png' properties='cover-image'/><item id='remote' href='https://example.invalid/cover.png' media-type='image/png' properties='cover-image'/>")
        XCTAssertTrue(try nodes(rendered(), "//header//img").isEmpty)
    }

    func testEPUB3ContentsHierarchyUnicodeAndContainment() throws {
        try makeBook([("Text/one.xhtml", "<h1>One</h1>"), ("Text/two.xhtml", "<h1 id='café'>Two</h1>")])
        try addPackageInformation(items: "<item id='nav' href='nav.xhtml' media-type='application/xhtml+xml' properties='other nav'/>")
        try write("OPS/nav.xhtml", "<html xmlns:ops='http://www.idpf.org/2007/ops'><body><nav ops:type='landmarks'><ol><li><a href='Text/one.xhtml'>Wrong outline</a></li></ol></nav><nav ops:type='toc'><ol><li><span>Part &amp; One</span><ol><li><a href='Text/two.xhtml#caf%C3%A9'>Unicode <em>chapter</em><script>bad()</script></a></li></ol></li><li><a href='https://example.invalid/'>Remote</a></li><li><a href='../../outside.xhtml'>Outside</a></li><li><a href='nav.xhtml'>Not in spine</a></li><li><a href='Text/one.xhtml#missing'>Missing target</a></li></ol></nav></body></html>")
        let html = try rendered()
        XCTAssertEqual(try nodes(html, "//nav[@aria-label='Table of contents']//a/@href").compactMap(\.stringValue), ["#ch1-a0"])
        XCTAssertEqual(try nodes(html, "//nav[@aria-label='Table of contents']//a").first?.stringValue, "Unicode chapter")
        XCTAssertEqual(try nodes(html, "//nav[@aria-label='Table of contents']/ol/li/span").first?.stringValue, "Part & One")
        XCTAssertFalse(html.contains("bad()"))
        XCTAssertFalse(html.contains("Wrong outline"))
    }

    func testNCXContentsAndDamagedNavFallback() throws {
        try makeBook([("Text/one.xhtml", "<h1>One</h1>"), ("Text/two.xhtml", "<p id='note'>Two</p>")])
        try addPackageInformation(items: "<item id='nav' href='broken.xhtml' media-type='application/xhtml+xml' properties='nav'/><item id='ncx' href='toc.ncx' media-type='application/x-dtbncx+xml'/>", spineAttributes: "toc='ncx'")
        try write("OPS/broken.xhtml", "broken optional navigation")
        try write("OPS/toc.ncx", "<ncx><navMap><navPoint><navLabel><text>First</text></navLabel><content src='Text/one.xhtml'/><navPoint><navLabel><text>Second</text></navLabel><content src='Text/two.xhtml#note'/></navPoint></navPoint></navMap></ncx>")
        XCTAssertEqual(try nodes(rendered(), "//nav[@aria-label='Table of contents']//a/@href").compactMap(\.stringValue), ["#ch0", "#ch1-a0"])
        try write("OPS/toc.ncx", "<!DOCTYPE ncx [<!ENTITY secret SYSTEM 'file:///etc/passwd'>]><ncx><navMap>&secret;</navMap></ncx>")
        XCTAssertEqual(try nodes(rendered(), "//nav[@aria-label='Table of contents']//a").compactMap(\.stringValue), ["One", "Chapter 2"])
    }

    func testContentsPrefersEPUB3OverNCX() throws {
        let fixtures = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
        try makeBook()
        try addPackageInformation(items: "<item id='nav' href='nav.xhtml' media-type='application/xhtml+xml' properties='nav'/><item id='ncx' href='toc.ncx' media-type='application/x-dtbncx+xml'/>", spineAttributes: "toc='ncx'")
        let nav = try String(contentsOf: fixtures.appendingPathComponent("epub3-rtl-svg/OPS/nav.xhtml"), encoding: .utf8).replacingOccurrences(of: "Text/chapter.xhtml", with: "Text/one.xhtml")
        try write("OPS/nav.xhtml", nav)
        try write("OPS/toc.ncx", "<ncx><navMap><navPoint><navLabel><text>Legacy</text></navLabel><content src='Text/one.xhtml'/></navPoint></navMap></ncx>")
        XCTAssertEqual(try nodes(rendered(), "//nav[@aria-label='Table of contents']//a").compactMap(\.stringValue), ["Chapter"])
    }

    func testOptionalInformationHasEntryDepthAndLabelBounds() throws {
        try makeBook()
        try addPackageInformation("<dc:title>\(String(repeating: "T", count: 2_048))</dc:title>", items: "<item id='nav' href='nav.xhtml' media-type='application/xhtml+xml' properties='nav'/>")
        let repeated = String(repeating: "<li><a href='Text/one.xhtml'>Chapter</a></li>", count: 1_050)
        try write("OPS/nav.xhtml", "<html xmlns:epub='http://www.idpf.org/2007/ops'><nav epub:type='toc'><ol>\(repeated)</ol></nav></html>")
        let package = try EPUBParser().parsePackage(at: book)
        XCTAssertEqual(package.metadata.title?.count, 1_024)
        XCTAssertEqual(package.navigation.count, 1_000)
        let deep = String(repeating: "<li><span>Part</span><ol>", count: 40) + "<li><a href='Text/one.xhtml'>Deep</a></li>" + String(repeating: "</ol></li>", count: 40)
        try write("OPS/nav.xhtml", "<html xmlns:epub='http://www.idpf.org/2007/ops'><nav epub:type='toc'><ol>\(deep)</ol></nav></html>")
        XCTAssertEqual(try nodes(rendered(), "//nav[@aria-label='Table of contents']//a/@href").compactMap(\.stringValue), ["#ch0"])
    }

}
