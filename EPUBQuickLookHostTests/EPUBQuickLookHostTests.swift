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
        XCTAssertEqual(webView.frame.width, provider.view.bounds.width)
        XCTAssertGreaterThan(webView.frame.height, 0)
        XCTAssertLessThan(webView.frame.height, provider.view.bounds.height)
        XCTAssertEqual(webView.frame.minY, 0)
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
        let anchors = try await webView.evaluateJavaScript("Array.from(document.querySelectorAll('main a')).map(a => a.getAttribute('href'))") as? [String]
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
            // Measure disclosure layout independently of Finder's remote input
            // routing. Report only timings, never private book text or paths.
            let disclosureMS = try await webView.evaluateJavaScript("""
            (() => {
              const details = document.querySelector('#book-contents');
              const start = performance.now();
              details.open = true;
              void document.body.offsetHeight;
              details.open = false;
              void document.body.offsetHeight;
              return performance.now() - start;
            })()
            """) as? Double
            print("Private corpus contents expand/collapse layout: \(disclosureMS ?? -1) ms")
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
    func testRejectedBooksShowTheReasonAndRecover() async throws {
        let encrypted = try fixture()
        let damaged = FileManager.default.temporaryDirectory.appendingPathComponent("EPUBDamaged-\(UUID()).epub")
        let readable = try fixture()
        defer { for url in [encrypted, damaged, readable] { try? FileManager.default.removeItem(at: url) } }
        try FileManager.default.createDirectory(at: encrypted.appendingPathComponent("META-INF"), withIntermediateDirectories: true)
        try "<encryption><EncryptedData><CipherData><CipherReference URI='one.xhtml'/></CipherData></EncryptedData></encryption>"
            .write(to: encrypted.appendingPathComponent("META-INF/encryption.xml"), atomically: true, encoding: .utf8)
        try Data("not a ZIP archive".utf8).write(to: damaged)

        let provider = PreviewProvider()
        func open(_ book: URL) async {
            let finished = expectation(description: "Preview finished")
            var calls = 0
            provider.preparePreviewOfFile(at: book) { error in
                calls += 1
                // An error here would make Quick Look hide the message.
                XCTAssertNil(error)
                finished.fulfill()
            }
            await fulfillment(of: [finished], timeout: 15)
            XCTAssertEqual(calls, 1)
        }
        let webView = try XCTUnwrap(provider.view.subviews.compactMap { $0 as? WKWebView }.first)
        let button = try XCTUnwrap(provider.view.subviews.compactMap { $0 as? NSButton }.first)
        let message = try XCTUnwrap(provider.view.subviews.compactMap { $0 as? NSTextField }.first)
        for (book, reason) in [(encrypted, "This book contains encrypted chapters. Open it in its authorized reading app."),
                               (damaged, "The EPUB archive is damaged or contains unsupported file entries.")] {
            await open(book)
            XCTAssertEqual(message.stringValue, reason)
            XCTAssertFalse(message.isHidden)
            XCTAssertTrue(webView.isHidden)
            XCTAssertTrue(button.isHidden)
            // The message must also fit Finder's narrow preview pane.
            provider.view.frame = NSRect(x: 0, y: 0, width: 260, height: 170)
            provider.view.layoutSubtreeIfNeeded()
            XCTAssertTrue(provider.view.bounds.contains(message.frame), "\(message.frame)")
        }
        await open(readable)
        XCTAssertTrue(message.isHidden)
        XCTAssertFalse(webView.isHidden)
        XCTAssertFalse(button.isHidden)
        provider.viewDidDisappear()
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
                _ = try await webView.evaluateJavaScript("document.querySelector('main a').click()")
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

    @MainActor
    func testMetadataAndContentsNavigateWithPublisherScriptsDisabled() async throws {
        let book = try fixture()
        defer { try? FileManager.default.removeItem(at: book) }
        let opf = "<package><metadata xmlns:dc='http://purl.org/dc/elements/1.1/'><dc:title>Navigation fixture</dc:title><dc:creator>Test author with a long unbroken name ABCDEFGHIJKLMNOPQRSTUVWXYZ</dc:creator></metadata><manifest><item id='one' href='one.xhtml' media-type='application/xhtml+xml'/><item id='two' href='two.xhtml' media-type='application/xhtml+xml'/><item id='nav' href='nav.xhtml' media-type='application/xhtml+xml' properties='nav'/></manifest><spine><itemref idref='one'/><itemref idref='two'/></spine></package>"
        try opf.write(to: book.appendingPathComponent("book.opf"), atomically: true, encoding: .utf8)
        try "<html><body><h1>Second chapter</h1><p id='café'>Target</p></body></html>".write(to: book.appendingPathComponent("two.xhtml"), atomically: true, encoding: .utf8)
        try "<html xmlns:epub='http://www.idpf.org/2007/ops'><nav epub:type='toc'><ol><li><a href='two.xhtml#caf%C3%A9'>Second chapter target</a></li></ol></nav></html>".write(to: book.appendingPathComponent("nav.xhtml"), atomically: true, encoding: .utf8)
        let provider = PreviewProvider()
        defer { provider.viewDidDisappear() }
        let ready = expectation(description: "Contents preview loaded")
        provider.preparePreviewOfFile(at: book) { error in XCTAssertNil(error); ready.fulfill() }
        await fulfillment(of: [ready], timeout: 15)
        let web = try XCTUnwrap(provider.view.subviews.compactMap { $0 as? WKWebView }.first)
        XCTAssertFalse(web.configuration.defaultWebpagePreferences.allowsContentJavaScript)
        let title = try await web.evaluateJavaScript("document.querySelector('.book-header h1').innerText") as? String
        XCTAssertEqual(title, "Navigation fixture")
        let startReadingLinks = try await web.evaluateJavaScript("document.querySelectorAll('.book-header a[href=\"#content\"]').length") as? Int
        XCTAssertEqual(startReadingLinks, 0)
        provider.view.frame = NSRect(x: 0, y: 0, width: 200, height: 1_100)
        provider.view.layoutSubtreeIfNeeded()
        let fits = try await web.evaluateJavaScript("document.documentElement.scrollWidth <= document.documentElement.clientWidth") as? Bool
        XCTAssertEqual(fits, true)
        let contents = try XCTUnwrap(provider.view.subviews.compactMap { $0 as? NSButton }.first)
        XCTAssertTrue(contents.isEnabled)
        XCTAssertEqual(contents.state, .off)
        let closed = try await web.evaluateJavaScript("document.querySelector('#book-contents').open") as? Bool
        XCTAssertEqual(closed, false)
        let summaryHidden = try await web.evaluateJavaScript("getComputedStyle(document.querySelector('#book-contents summary')).display === 'none'") as? Bool
        XCTAssertEqual(summaryHidden, true)
        contents.performClick(nil)
        XCTAssertEqual(contents.state, .on)
        try await waitForContents(true, in: web)
        contents.performClick(nil)
        XCTAssertEqual(contents.state, .off)
        try await waitForContents(false, in: web)
        contents.performClick(nil)
        try await waitForContents(true, in: web)
        let index = try XCTUnwrap(web.url)
        _ = try await web.evaluateJavaScript("document.querySelector('#book-contents a').click()")
        for _ in 0..<20 {
            if web.url?.fragment == "ch1-a0" { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(web.url?.path, index.path)
        XCTAssertEqual(web.url?.fragment, "ch1-a0")
        contents.performClick(nil)
        try await waitForContents(false, in: web)
        _ = try await web.evaluateJavaScript("document.querySelector('footer a').click()")
        for _ in 0..<20 {
            if web.url?.fragment == "book-contents" { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(web.url?.fragment, "book-contents")
        XCTAssertEqual(contents.state, .on)
        try await waitForContents(true, in: web)
        let executed = try await web.evaluateJavaScript("document.body.dataset.executed || 'no'") as? String
        XCTAssertEqual(executed, "no")
    }

    @MainActor
    private func waitForContents(_ open: Bool, in web: WKWebView) async throws {
        for _ in 0..<50 {
            let current = try await web.evaluateJavaScript("document.getElementById('book-contents').open") as? Bool
            if current == open { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Contents did not reach the requested state")
    }

    @MainActor
    func testNativeContentsRapidToggleReplacementAndTeardown() async throws {
        let book = try fixture()
        defer { try? FileManager.default.removeItem(at: book) }
        let provider = PreviewProvider()
        let contents = try XCTUnwrap(provider.view.subviews.compactMap { $0 as? NSButton }.first)
        XCTAssertFalse(contents.isEnabled)
        let ready = expectation(description: "Contents control ready")
        provider.preparePreviewOfFile(at: book) { error in XCTAssertNil(error); ready.fulfill() }
        await fulfillment(of: [ready], timeout: 15)
        let web = try XCTUnwrap(provider.view.subviews.compactMap { $0 as? WKWebView }.first)
        contents.performClick(nil)
        contents.performClick(nil)
        contents.performClick(nil)
        try await waitForContents(true, in: web)
        XCTAssertEqual(contents.state, .on)
        let replacement = expectation(description: "Replacement contents ready")
        provider.preparePreviewOfFile(at: book) { error in XCTAssertNil(error); replacement.fulfill() }
        XCTAssertFalse(contents.isEnabled)
        XCTAssertEqual(contents.state, .off)
        await fulfillment(of: [replacement], timeout: 15)
        try await waitForContents(false, in: web)
        XCTAssertTrue(contents.isEnabled)
        contents.performClick(nil)
        provider.viewDidDisappear()
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertFalse(contents.isEnabled)
        XCTAssertEqual(contents.state, .off)
    }

}
