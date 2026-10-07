import XCTest
import AppKit
import WebKit

// Compile the extension's actual controller into this test bundle so its
// completion and WebKit behavior can be exercised without Finder registration.
final class EPUBQuickLookHostTests: XCTestCase {
    private func fixture() throws -> URL {
        let book = FileManager.default.temporaryDirectory.appendingPathComponent("EPUBWebKitTests-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: book, withIntermediateDirectories: true)
        try "<package><manifest><item id='one' href='one.xhtml' media-type='application/xhtml+xml'/></manifest><spine><itemref idref='one'/></spine></package>".write(to: book.appendingPathComponent("book.opf"), atomically: true, encoding: .utf8)
        try "<html><body><h1>Readable fixture</h1><p id='note'>Footnote</p><a href='#note'>Jump</a><script>document.body.dataset.executed='yes'</script><img src='https://example.invalid/tracker'/></body></html>".write(to: book.appendingPathComponent("one.xhtml"), atomically: true, encoding: .utf8)
        return book
    }

    @MainActor
    func testPreviewHasUsableInitialLayout() throws {
        let provider = PreviewProvider()
        provider.view.layoutSubtreeIfNeeded()
        let webView = try XCTUnwrap(provider.view.subviews.compactMap { $0 as? WKWebView }.first)
        XCTAssertGreaterThan(provider.view.bounds.width, 0)
        XCTAssertGreaterThan(provider.view.bounds.height, 0)
        XCTAssertEqual(webView.frame.size, provider.view.bounds.size)
    }

    @MainActor
    func testCompletionWaitsForReadableWebKitDocument() async throws {
        let book = try fixture()
        defer { try? FileManager.default.removeItem(at: book) }
        let provider = PreviewProvider()
        let loaded = expectation(description: "Final preview navigation finished")
        var calls = 0
        provider.preparePreviewOfFile(at: book) { error in
            calls += 1
            XCTAssertNil(error)
            loaded.fulfill()
        }
        await fulfillment(of: [loaded], timeout: 15)
        let webView = try XCTUnwrap(provider.view.subviews.compactMap { $0 as? WKWebView }.first)
        XCTAssertFalse(webView.isHidden)
        XCTAssertFalse(webView.configuration.defaultWebpagePreferences.allowsContentJavaScript)
        XCTAssertFalse(webView.configuration.websiteDataStore.isPersistent)
        let content = try await webView.evaluateJavaScript("document.querySelector('main').innerText") as? String
        XCTAssertTrue(content?.contains("Readable fixture") == true)
        let scriptRan = try await webView.evaluateJavaScript("document.body.dataset.executed || 'no'") as? String
        XCTAssertEqual(scriptRan, "no")
        let anchors = try await webView.evaluateJavaScript("Array.from(document.querySelectorAll('a')).map(a => a.getAttribute('href'))") as? [String]
        XCTAssertEqual(anchors, ["#ch0-a0"])
        let previewURL = try XCTUnwrap(webView.url)
        provider.viewDidDisappear()
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: previewURL.path))
    }

    @MainActor
    func testPrivateCorpusRendersInWebKitWhenProvided() async throws {
        guard let path = ProcessInfo.processInfo.environment["EPUB_TEST_BOOKS_DIRECTORY"] else {
            throw XCTSkip("Set EPUB_TEST_BOOKS_DIRECTORY for private corpus rendering.")
        }
        let books = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "epub" }
        XCTAssertFalse(books.isEmpty)
        for book in books {
            let provider = PreviewProvider()
            provider.view.frame = NSRect(x: 0, y: 0, width: 900, height: 1_100)
            provider.view.layoutSubtreeIfNeeded()
            let loaded = expectation(description: "Private book rendered")
            provider.preparePreviewOfFile(at: book) { error in
                XCTAssertNil(error)
                loaded.fulfill()
            }
            await fulfillment(of: [loaded], timeout: 25)
            let webView = try XCTUnwrap(provider.view.subviews.compactMap { $0 as? WKWebView }.first)
            let textLength = try await webView.evaluateJavaScript("document.querySelector('main').innerText.length") as? Int
            XCTAssertGreaterThan(textLength ?? 0, 100)
            let brokenImages = try await webView.evaluateJavaScript("Array.from(document.images).filter(img => img.hasAttribute('src') && (!img.complete || img.naturalWidth === 0)).length") as? Int
            XCTAssertEqual(brokenImages, 0)
            provider.viewDidDisappear()
        }
    }

    @MainActor
    func testCancellationCompletesExactlyOnce() async throws {
        let book = try fixture()
        defer { try? FileManager.default.removeItem(at: book) }
        let provider = PreviewProvider()
        var calls = 0
        provider.preparePreviewOfFile(at: book) { error in
            calls += 1
            XCTAssertTrue(error is CancellationError)
        }
        provider.viewDidDisappear()
        provider.viewDidDisappear()
        XCTAssertEqual(calls, 1)
    }

    @MainActor
    func testMissingFileCompletesWithErrorExactlyOnce() async throws {
        let provider = PreviewProvider()
        let failed = expectation(description: "Unreadable file failed")
        var calls = 0
        provider.preparePreviewOfFile(at: URL(fileURLWithPath: "/nonexistent-\(UUID()).epub")) { error in
            calls += 1
            XCTAssertNotNil(error)
            failed.fulfill()
        }
        await fulfillment(of: [failed], timeout: 10)
        provider.viewDidDisappear()
        XCTAssertEqual(calls, 1)
    }

    @MainActor
    func testReplacementCancelsPreviousRequest() async throws {
        let book = try fixture()
        defer { try? FileManager.default.removeItem(at: book) }
        let provider = PreviewProvider()
        var previousCalls = 0
        provider.preparePreviewOfFile(at: book) { error in
            previousCalls += 1
            XCTAssertTrue(error is CancellationError)
        }
        let loaded = expectation(description: "Replacement loaded")
        provider.preparePreviewOfFile(at: book) { error in
            XCTAssertNil(error)
            loaded.fulfill()
        }
        await fulfillment(of: [loaded], timeout: 15)
        XCTAssertEqual(previousCalls, 1)
        provider.viewDidDisappear()
    }
}
