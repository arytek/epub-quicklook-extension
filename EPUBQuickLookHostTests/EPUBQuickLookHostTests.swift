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

    @MainActor
    private final class NavigationObserver: NSObject, WKNavigationDelegate {
        let loaded: XCTestExpectation
        init(_ loaded: XCTestExpectation) { self.loaded = loaded }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded.fulfill() }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            XCTFail("Probe navigation failed: \(error)")
            loaded.fulfill()
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            XCTFail("Probe navigation failed: \(error)")
            loaded.fulfill()
        }
    }

    @MainActor
    func testAuthoredCorpusRendersInWebKit() async throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["EPUB_FIXTURE_BOOKS_DIRECTORY"], "Run scripts/test-preview.sh to generate the fixture EPUBs.")
        let books = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "epub" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertEqual(books.count, 7)
        for book in books {
            let provider = PreviewProvider()
            let loaded = expectation(description: "Authored EPUB rendered")
            provider.preparePreviewOfFile(at: book) { error in
                XCTAssertNil(error, book.lastPathComponent)
                loaded.fulfill()
            }
            await fulfillment(of: [loaded], timeout: 25)
            let webView = try XCTUnwrap(provider.view.subviews.compactMap { $0 as? WKWebView }.first)
            let readable = try await webView.evaluateJavaScript("document.querySelector('main').innerText.length") as? Int
            let imageCount = try await webView.evaluateJavaScript("document.images.length") as? Int
            XCTAssertTrue((readable ?? 0) > 10 || (imageCount ?? 0) > 0, book.lastPathComponent)
            let broken = try await webView.evaluateJavaScript("Array.from(document.images).filter(i => i.hasAttribute('src') && (!i.complete || i.naturalWidth === 0)).length") as? Int
            XCTAssertEqual(broken, 0, book.lastPathComponent)
            if book.lastPathComponent == "epub3-rtl-svg.epub" {
                let direction = try await webView.evaluateJavaScript("getComputedStyle(document.querySelector('section')).direction") as? String
                XCTAssertEqual(direction, "rtl")
            }
            if book.lastPathComponent == "epub2-nested.epub" {
                // Exercise actual fragment navigation, not just the serialized href.
                let previousURL = webView.url
                _ = try await webView.evaluateJavaScript("document.querySelector('a').click()")
                let destination = expectation(description: "Footnote target navigated")
                Task { @MainActor in
                    for _ in 0..<100 {
                        if webView.url?.fragment == "ch1-a0" { destination.fulfill(); return }
                        try? await Task.sleep(nanoseconds: 10_000_000)
                    }
                    destination.fulfill()
                }
                await fulfillment(of: [destination], timeout: 3)
                XCTAssertEqual(webView.url?.path, previousURL?.path)
                XCTAssertEqual(webView.url?.fragment, "ch1-a0")
            }
            provider.viewDidDisappear()
        }
    }

    @MainActor
    func testOfflinePolicyBlocksObservedHTTPRequests() async throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("EPUBPreviewCore/Tests/EPUBPreviewCoreTests/Fixtures")
        let pixel = try Data(contentsOf: fixtures.appendingPathComponent("svg-assets/OPS/Images/pixel.png"))
        let server = try LoopbackHTTPProbe(responseBody: pixel)
        try await server.start()
        defer { server.stop() }

        let control = WKWebView(frame: .zero)
        let controlLoaded = expectation(description: "Unrestricted image control loaded")
        let controlObserver = NavigationObserver(controlLoaded)
        control.navigationDelegate = controlObserver
        control.loadHTMLString("<html><body><img src='\(try server.url("control.png").absoluteString)'/></body></html>", baseURL: nil)
        await fulfillment(of: [controlLoaded], timeout: 15)
        XCTAssertTrue(server.paths.contains("/control.png"), "The positive control must reach the listener.")
        control.stopLoading()
        server.reset()

        let book = try fixture()
        defer { try? FileManager.default.removeItem(at: book) }
        let imageURL = try server.url("blocked.png").absoluteString
        let styleURL = try server.url("blocked.css").absoluteString
        try "<html><body><p>Offline resource probe</p><img src='\(imageURL)'/><svg xmlns='http://www.w3.org/2000/svg'><image href='\(imageURL)'/></svg><img src='cover.svg'/></body></html>".write(to: book.appendingPathComponent("one.xhtml"), atomically: true, encoding: .utf8)
        try "<svg xmlns='http://www.w3.org/2000/svg'><text>Safe SVG</text><image href='\(imageURL)'/><style>@import url(\(styleURL));</style></svg>".write(to: book.appendingPathComponent("cover.svg"), atomically: true, encoding: .utf8)
        let provider = PreviewProvider()
        defer { provider.viewDidDisappear() }
        let loaded = expectation(description: "Sanitized offline preview loaded")
        provider.preparePreviewOfFile(at: book) { error in
            XCTAssertNil(error)
            loaded.fulfill()
        }
        await fulfillment(of: [loaded], timeout: 15)
        XCTAssertEqual(server.paths, [])
        let webView = try XCTUnwrap(provider.view.subviews.compactMap { $0 as? WKWebView }.first)
        let index = try XCTUnwrap(webView.url)

        // Deliberately replace only the generated test preview with raw markup
        // and no CSP. This verifies the installed rule list independently of
        // sanitizer/CSP behavior; the source book remains untouched.
        let rawHTML = "<html><head><link rel='stylesheet' href='\(styleURL)'/></head><body><p>Rule-list probe</p><img src='\(imageURL)'/></body></html>"
        try rawHTML.write(to: index, atomically: true, encoding: .utf8)
        let blocked = expectation(description: "Raw resource probe loaded with rule list")
        let blockedObserver = NavigationObserver(blocked)
        webView.navigationDelegate = blockedObserver
        webView.loadFileURL(index, allowingReadAccessTo: index.deletingLastPathComponent())
        await fulfillment(of: [blocked], timeout: 15)
        let rawText = try await webView.evaluateJavaScript("document.querySelector('p').innerText") as? String
        XCTAssertEqual(rawText, "Rule-list probe")
        XCTAssertEqual(server.paths, [])

        let unblocked = expectation(description: "Raw resource probe reached listener without rules")
        let unblockedObserver = NavigationObserver(unblocked)
        webView.navigationDelegate = unblockedObserver
        webView.configuration.userContentController.removeAllContentRuleLists()
        webView.loadFileURL(index, allowingReadAccessTo: index.deletingLastPathComponent())
        await fulfillment(of: [unblocked], timeout: 15)
        XCTAssertTrue(server.paths.contains("/blocked.png"))
        XCTAssertTrue(server.paths.contains("/blocked.css"))
    }

}
