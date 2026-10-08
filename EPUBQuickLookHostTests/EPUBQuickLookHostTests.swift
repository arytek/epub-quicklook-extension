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
        provider.view.frame = NSRect(x: 0, y: 0, width: 200, height: 1_100)
        provider.view.layoutSubtreeIfNeeded()
        let fits = try await web.evaluateJavaScript("document.documentElement.scrollWidth <= document.documentElement.clientWidth") as? Bool
        XCTAssertEqual(fits, true)
        let closed = try await web.evaluateJavaScript("document.querySelector('#book-contents').open") as? Bool
        XCTAssertEqual(closed, false)
        _ = try await web.evaluateJavaScript("document.querySelector('#book-contents summary').click()")
        let opened = try await web.evaluateJavaScript("document.querySelector('#book-contents').open") as? Bool
        XCTAssertEqual(opened, true)
        let index = try XCTUnwrap(web.url)
        _ = try await web.evaluateJavaScript("document.querySelector('#book-contents a').click()")
        for _ in 0..<20 {
            if web.url?.fragment == "ch1-a0" { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(web.url?.path, index.path)
        XCTAssertEqual(web.url?.fragment, "ch1-a0")
        _ = try await web.evaluateJavaScript("document.querySelector('footer a').click()")
        for _ in 0..<20 {
            if web.url?.fragment == "book-contents" { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(web.url?.fragment, "book-contents")
    }

    @MainActor
    private func searchControl<T: NSView>(_ identifier: String, in root: NSView, as type: T.Type) throws -> T {
        func find(_ view: NSView) -> T? {
            if view.identifier?.rawValue == identifier { return view as? T }
            for child in view.subviews { if let result = find(child) { return result } }
            return nil
        }
        return try XCTUnwrap(find(root))
    }

    @MainActor
    private func waitForSearch(_ expected: String, in provider: PreviewProvider) async throws {
        let label = try searchControl("preview-search-status", in: provider.view, as: NSTextField.self)
        for _ in 0..<100 {
            if label.stringValue == expected { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(label.stringValue, expected)
    }

    @MainActor
    private func submit(_ query: String, in provider: PreviewProvider) throws {
        let field = try searchControl("preview-search-field", in: provider.view, as: NSSearchField.self)
        field.stringValue = query
        provider.controlTextDidChange(Notification(name: NSText.didChangeNotification, object: field))
        field.sendAction(field.action!, to: field.target)
    }

    @MainActor
    private func loadSearchFixture() async throws -> (URL, PreviewProvider, WKWebView) {
        let book = try fixture()
        let filler = String(repeating: "<p>Ordinary filler paragraph to separate the matches vertically.</p>", count: 100)
        let chapter = "<html><body><h1>Search fixture</h1><p id='first'>Café <em>moon</em></p>\(filler)<p id='last'>Café <strong>moon</strong></p><script>document.body.dataset.executed='yes'</script></body></html>"
        try chapter.write(to: book.appendingPathComponent("one.xhtml"), atomically: true, encoding: .utf8)
        let provider = PreviewProvider()
        let loaded = expectation(description: "Search fixture ready")
        provider.preparePreviewOfFile(at: book) { error in XCTAssertNil(error); loaded.fulfill() }
        await fulfillment(of: [loaded], timeout: 15)
        let web = try XCTUnwrap(provider.view.subviews.compactMap { $0 as? WKWebView }.first)
        return (book, provider, web)
    }

    @MainActor
    func testNativeSearchSelectsInlineUnicodeMatchesAndWrapsBothDirections() async throws {
        let (book, provider, web) = try await loadSearchFixture()
        defer { provider.viewDidDisappear(); try? FileManager.default.removeItem(at: book) }
        let next = try searchControl("preview-search-next", in: provider.view, as: NSButton.self)
        let previous = try searchControl("preview-search-previous", in: provider.view, as: NSButton.self)
        XCTAssertFalse(next.isEnabled)
        try submit("CAFÉ moon", in: provider)
        try await waitForSearch("Match found", in: provider)
        let selection = "window.getSelection().anchorNode.parentElement.closest('p').id"
        let selectedText = try await web.evaluateJavaScript("window.getSelection().toString()") as? String
        XCTAssertEqual(selectedText, "Café moon")
        let first = try await web.evaluateJavaScript(selection) as? String
        XCTAssertEqual(first, "ch0-a0")
        next.performClick(nil)
        try await waitForSearch("Match found", in: provider)
        let second = try await web.evaluateJavaScript(selection) as? String
        XCTAssertEqual(second, "ch0-a1")
        let scroll = try await web.evaluateJavaScript("window.scrollY") as? Double
        XCTAssertGreaterThan(scroll ?? 0, 1_000)
        previous.performClick(nil)
        try await waitForSearch("Match found", in: provider)
        let back = try await web.evaluateJavaScript(selection) as? String
        XCTAssertEqual(back, "ch0-a0")
        previous.performClick(nil)
        try await waitForSearch("Match found", in: provider)
        let wrapped = try await web.evaluateJavaScript(selection) as? String
        XCTAssertEqual(wrapped, "ch0-a1")
        next.performClick(nil)
        try await waitForSearch("Match found", in: provider)
        let forwardWrap = try await web.evaluateJavaScript(selection) as? String
        XCTAssertEqual(forwardWrap, "ch0-a0")
        XCTAssertFalse(web.configuration.defaultWebpagePreferences.allowsContentJavaScript)
        let executed = try await web.evaluateJavaScript("document.body.dataset.executed || 'no'") as? String
        XCTAssertEqual(executed, "no")
    }

    @MainActor
    func testSearchClearNoMatchesBoundsAndRapidQueries() async throws {
        let (book, provider, web) = try await loadSearchFixture()
        defer { provider.viewDidDisappear(); try? FileManager.default.removeItem(at: book) }
        // Query text is passed to the native API, never evaluated as code.
        try submit("');document.body.dataset.executed='yes';//", in: provider)
        try await waitForSearch("No matches", in: provider)
        let next = try searchControl("preview-search-next", in: provider.view, as: NSButton.self)
        XCTAssertFalse(next.isEnabled)
        let field = try searchControl("preview-search-field", in: provider.view, as: NSSearchField.self)
        field.stringValue = "Café moon"
        provider.controlTextDidChange(Notification(name: NSText.didChangeNotification, object: field))
        XCTAssertFalse(next.isEnabled)
        try await waitForSearch("Match found", in: provider)
        let debounced = try await web.evaluateJavaScript("window.getSelection().toString()") as? String
        XCTAssertEqual(debounced, "Café moon")
        try submit("Café moon", in: provider)
        try submit("absent phrase", in: provider)
        try submit("Ordinary filler", in: provider)
        try await waitForSearch("Match found", in: provider)
        let latest = try await web.evaluateJavaScript("window.getSelection().toString()") as? String
        XCTAssertEqual(latest, "Ordinary filler")
        try submit("", in: provider)
        try await waitForSearch("", in: provider)
        let cleared = try await web.evaluateJavaScript("window.getSelection().toString()") as? String
        XCTAssertEqual(cleared, "")
        XCTAssertFalse(next.isEnabled)
        try submit(String(repeating: "a", count: 513), in: provider)
        try await waitForSearch("Use up to 512 characters", in: provider)
        XCTAssertFalse(next.isEnabled)
        let executed = try await web.evaluateJavaScript("document.body.dataset.executed || 'no'") as? String
        XCTAssertEqual(executed, "no")
    }

    @MainActor
    func testSearchResetsOnReplacementAndTeardown() async throws {
        let (book, provider, _) = try await loadSearchFixture()
        defer { provider.viewDidDisappear(); try? FileManager.default.removeItem(at: book) }
        try submit("Café moon", in: provider)
        let ready = expectation(description: "Replacement ready")
        provider.preparePreviewOfFile(at: book) { error in XCTAssertNil(error); ready.fulfill() }
        let field = try searchControl("preview-search-field", in: provider.view, as: NSSearchField.self)
        let label = try searchControl("preview-search-status", in: provider.view, as: NSTextField.self)
        XCTAssertEqual(field.stringValue, "")
        XCTAssertFalse(field.isEnabled)
        await fulfillment(of: [ready], timeout: 15)
        XCTAssertTrue(field.isEnabled)
        XCTAssertEqual(label.stringValue, "")
        provider.view.frame = NSRect(x: 0, y: 0, width: 200, height: 1_100)
        provider.view.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(field.frame.width, 50)
        try submit("Ordinary filler", in: provider)
        provider.viewDidDisappear()
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(field.stringValue, "")
        XCTAssertEqual(label.stringValue, "")
        XCTAssertFalse(field.isEnabled)
    }

}
