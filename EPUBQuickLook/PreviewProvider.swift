import AppKit
import WebKit
import QuickLookUI
import EPUBPreviewCore
import os

// Quick Look documents this callback as main-thread-only, but its Objective-C
// protocol has no actor annotation. The conformance preserves AppKit isolation.
@MainActor
final class PreviewProvider: NSViewController, @preconcurrency QLPreviewingController, WKNavigationDelegate, NSSearchFieldDelegate {
    private var webView: WKWebView!
    private let searchField = NSSearchField()
    private let previousMatch = NSButton()
    private let nextMatch = NSButton()
    private let searchStatus = NSTextField(labelWithString: "")
    private var searchDelay: Task<Void, Never>?
    private var searchRevision = UUID()
    private var searchReady = false
    private let progress = NSProgressIndicator()
    private let status = NSTextField(wrappingLabelWithString: "Preparing EPUB…")
    private let log = Logger(subsystem: "arytek.EPUBQuickLookHost", category: "Preview")
    private var requestID = UUID()
    private var worker: Task<PreparedPreview, Error>?
    private var preparation: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var preview: PreparedPreview?
    private var navigation: WKNavigation?
    private var completion: ((Error?) -> Void)?
    private var preparationStartedAt: TimeInterval = 0

    override func loadView() {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.isHidden = true
        // Quick Look hosts this view remotely and can use its initial frame.
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 1_100))
        root.autoresizingMask = [.width, .height]
        let searchToolbar = makeSearchToolbar()
        root.addSubview(searchToolbar)
        searchToolbar.translatesAutoresizingMaskIntoConstraints = false
        progress.style = .spinning
        status.alignment = .center
        status.font = .systemFont(ofSize: 16)
        for child in [webView!, progress, status] as [NSView] {
            root.addSubview(child)
            child.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            searchToolbar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 8),
            searchToolbar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -8),
            searchToolbar.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
            webView.topAnchor.constraint(equalTo: searchToolbar.bottomAnchor, constant: 8),
            webView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            progress.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            progress.centerYAnchor.constraint(equalTo: root.centerYAnchor, constant: -24),
            status.topAnchor.constraint(equalTo: progress.bottomAnchor, constant: 16),
            status.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            status.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, multiplier: 0.85)
        ])
        view = root
        preferredContentSize = NSSize(width: 900, height: 1_100)
    }

    func preparePreviewOfFile(at url: URL, completionHandler: @escaping (Error?) -> Void) {
        _ = view
        cancelCurrent()
        let id = requestID
        preparationStartedAt = ProcessInfo.processInfo.systemUptime
        completion = completionHandler
        webView.isHidden = true
        status.stringValue = "Preparing EPUB…"
        status.isHidden = false
        progress.isHidden = false
        progress.startAnimation(nil)
        log.info("Preparing EPUB at \(url.path, privacy: .private)")

        let task = Task.detached(priority: .userInitiated) { try EPUBParser().preparePreview(at: url) }
        worker = task
        timeout = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 20_000_000_000) }
            catch { return }
            guard let self, self.requestID == id else { return }
            self.fail(EPUBParseError.timedOut)
        }
        preparation = Task { [weak self] in
            do {
                let prepared = try await task.value
                guard !Task.isCancelled else { prepared.cleanup(); return }
                // CSP blocks non-file content; this also covers image subresources.
                guard let rules = try await WKContentRuleListStore.default().compileContentRuleList(
                    forIdentifier: "EPUBQuickLookOffline-v2",
                    encodedContentRuleList: """
                    [{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},
                     {"trigger":{"url-filter":"^ftp://"},"action":{"type":"block"}},
                     {"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}}]
                    """) else { throw EPUBParseError.malformedChapter }
                guard let self, self.requestID == id, !Task.isCancelled else { prepared.cleanup(); return }
                self.log.info("Prepared \(prepared.chapterCount, privacy: .public) chapters in \(prepared.metrics.totalSeconds, privacy: .public)s")
                self.webView.configuration.userContentController.removeAllContentRuleLists()
                self.webView.configuration.userContentController.add(rules)
                self.preview = prepared
                self.navigation = self.webView.loadFileURL(prepared.indexURL, allowingReadAccessTo: prepared.workspaceURL)
                if self.navigation == nil { self.fail(EPUBParseError.malformedChapter) }
            } catch {
                guard let self, self.requestID == id, !Task.isCancelled else { return }
                self.fail(error)
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let navigation, navigation === self.navigation else { return }
        webView.isHidden = false
        searchReady = true
        searchField.isEnabled = true
        progress.stopAnimation(nil)
        progress.isHidden = true
        status.isHidden = true
        let elapsed = ProcessInfo.processInfo.systemUptime - preparationStartedAt
        log.info("Preview loaded at \(webView.frame.width, privacy: .public)×\(webView.frame.height, privacy: .public) after \(elapsed, privacy: .public)s")
        finish(nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard let navigation, navigation === self.navigation else { return }
        fail(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard let navigation, navigation === self.navigation else { return }
        fail(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        fail(EPUBParseError.malformedChapter)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, url.isFileURL,
              url.path == preview?.indexURL.path, url.query == nil,
              action.targetFrame?.isMainFrame == true else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        cancelCurrent()
    }

    private func makeSearchToolbar() -> NSStackView {
        searchField.placeholderString = "Search book"
        searchField.identifier = NSUserInterfaceItemIdentifier("preview-search-field")
        searchField.setAccessibilityLabel("Search book")
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(submitSearch(_:))
        searchField.sendsWholeSearchString = true
        searchField.isEnabled = false
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for (button, symbol, label, action) in [
            (previousMatch, "chevron.up", "Previous match", #selector(findPrevious(_:))),
            (nextMatch, "chevron.down", "Next match", #selector(findNext(_:)))
        ] {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            button.bezelStyle = .rounded
            button.imagePosition = .imageOnly
            button.toolTip = label
            button.setAccessibilityLabel(label)
            button.target = self
            button.action = action
            button.isEnabled = false
            button.widthAnchor.constraint(equalToConstant: 28).isActive = true
        }
        previousMatch.identifier = NSUserInterfaceItemIdentifier("preview-search-previous")
        nextMatch.identifier = NSUserInterfaceItemIdentifier("preview-search-next")
        searchStatus.identifier = NSUserInterfaceItemIdentifier("preview-search-status")
        searchStatus.font = .systemFont(ofSize: 11)
        searchStatus.setAccessibilityLabel("Search status")
        let row = NSStackView(views: [searchField, previousMatch, nextMatch])
        row.spacing = 4
        row.distribution = .fill
        let toolbar = NSStackView(views: [row, searchStatus])
        toolbar.orientation = .vertical
        toolbar.alignment = .leading
        toolbar.spacing = 4
        toolbar.setAccessibilityLabel("Search in book")
        row.widthAnchor.constraint(equalTo: toolbar.widthAnchor).isActive = true
        searchStatus.widthAnchor.constraint(equalTo: toolbar.widthAnchor).isActive = true
        return toolbar
    }

    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSSearchField === searchField else { return }
        searchDelay?.cancel()
        searchRevision = UUID()
        previousMatch.isEnabled = false
        nextMatch.isEnabled = false
        guard validateSearch() else { return }
        searchStatus.stringValue = "Searching…"
        let revision = searchRevision
        searchDelay = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 200_000_000) }
            catch { return }
            guard let self, self.searchRevision == revision else { return }
            self.search(backwards: false)
        }
    }

    @objc private func submitSearch(_ sender: Any?) {
        search(backwards: view.window?.currentEvent?.modifierFlags.contains(.shift) == true)
    }

    @objc private func findPrevious(_ sender: Any?) { search(backwards: true) }
    @objc private func findNext(_ sender: Any?) { search(backwards: false) }

    private func validateSearch() -> Bool {
        guard searchReady else { return false }
        let query = searchField.stringValue
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            searchStatus.stringValue = ""
            clearSearchSelection()
            return false
        }
        guard query.count <= 512 else {
            searchStatus.stringValue = "Use up to 512 characters"
            clearSearchSelection()
            return false
        }
        return true
    }

    private func search(backwards: Bool) {
        searchDelay?.cancel()
        searchDelay = nil
        searchRevision = UUID()
        previousMatch.isEnabled = false
        nextMatch.isEnabled = false
        guard validateSearch() else { return }
        let id = requestID
        let revision = searchRevision
        let query = searchField.stringValue
        let configuration = WKFindConfiguration()
        configuration.caseSensitive = false
        configuration.wraps = true
        configuration.backwards = backwards
        searchStatus.stringValue = "Searching…"
        // Public WebKit find selects and scrolls to the match, even with page JS off.
        webView.find(query, configuration: configuration) { [weak self] result in
            guard let self, self.requestID == id, self.searchRevision == revision, self.searchReady else { return }
            self.searchStatus.stringValue = result.matchFound ? "Match found" : "No matches"
            self.previousMatch.isEnabled = result.matchFound
            self.nextMatch.isEnabled = result.matchFound
            if !result.matchFound { self.clearSearchSelection() }
        }
    }

    private func clearSearchSelection() {
        // Native find with an empty string leaves the old selection behind. This
        // fixed app-owned command runs in an isolated world; it never uses query
        // text, reads book content, or enables publisher JavaScript.
        webView?.evaluateJavaScript("window.getSelection().removeAllRanges()", in: nil,
                                   in: .defaultClient, completionHandler: nil)
    }

    private func resetSearch() {
        searchDelay?.cancel()
        searchDelay = nil
        searchRevision = UUID()
        searchReady = false
        searchField.stringValue = ""
        searchField.isEnabled = false
        previousMatch.isEnabled = false
        nextMatch.isEnabled = false
        searchStatus.stringValue = ""
        clearSearchSelection()
    }

    private func finish(_ error: Error?) {
        timeout?.cancel()
        timeout = nil
        worker = nil
        preparation = nil
        let handler = completion
        completion = nil
        handler?(error)
    }

    private func fail(_ error: Error) {
        resetSearch()
        log.error("EPUB preparation failed: \(error.localizedDescription, privacy: .private)")
        worker?.cancel()
        webView.stopLoading()
        navigation = nil
        webView.isHidden = true
        progress.stopAnimation(nil)
        progress.isHidden = true
        status.stringValue = error.localizedDescription
        status.isHidden = false
        preview?.cleanup()
        preview = nil
        requestID = UUID()
        preparation?.cancel()
        finish(error)
    }

    private func cancelCurrent() {
        resetSearch()
        requestID = UUID()
        worker?.cancel()
        preparation?.cancel()
        timeout?.cancel()
        webView?.stopLoading()
        navigation = nil
        preview?.cleanup()
        preview = nil
        finish(CancellationError())
    }

    deinit {
        searchDelay?.cancel()
        worker?.cancel()
        preparation?.cancel()
        timeout?.cancel()
        preview?.cleanup()
    }
}
