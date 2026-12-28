import AppKit
import WebKit
import QuickLookUI
import EPUBPreviewCore
import os

@MainActor
private final class PreviewWebView: WKWebView {
    // Let an explicit click act on content while the preview is activating.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
private final class ContentsButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// Quick Look documents this callback as main-thread-only, but its Objective-C
// protocol has no actor annotation. The conformance preserves AppKit isolation.
@MainActor
final class PreviewProvider: NSViewController, @preconcurrency QLPreviewingController, WKNavigationDelegate {
    private var webView: WKWebView!
    private let contentsButton = ContentsButton()
    private var contentsReady = false
    private var contentsOpen = false
    private var contentsRevision = UUID()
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
    private static let readingSize = NSSize(width: 900, height: 1_100)
    private static let messageSize = NSSize(width: 560, height: 280)

    override func loadView() {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        webView = PreviewWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.isHidden = true
        // Quick Look hosts this view remotely and can use its initial frame.
        let root = NSView(frame: NSRect(origin: .zero, size: Self.readingSize))
        root.autoresizingMask = [.width, .height]
        contentsButton.title = "Contents"
        contentsButton.bezelStyle = .rounded
        contentsButton.setButtonType(.pushOnPushOff)
        contentsButton.imagePosition = .imageLeft
        contentsButton.identifier = NSUserInterfaceItemIdentifier("preview-contents-button")
        contentsButton.setAccessibilityLabel("Contents")
        contentsButton.toolTip = "Show or hide the table of contents"
        contentsButton.target = self
        contentsButton.action = #selector(toggleContents(_:))
        contentsButton.isEnabled = false
        updateContentsButton()
        root.addSubview(contentsButton)
        contentsButton.translatesAutoresizingMaskIntoConstraints = false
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
            contentsButton.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 8),
            contentsButton.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
            contentsButton.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -8),
            webView.topAnchor.constraint(equalTo: contentsButton.bottomAnchor, constant: 8),
            webView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            progress.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            progress.centerYAnchor.constraint(equalTo: root.centerYAnchor, constant: -24),
            status.topAnchor.constraint(equalTo: progress.bottomAnchor, constant: 16),
            status.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            status.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, multiplier: 0.85)
        ])
        view = root
        preferredContentSize = Self.readingSize
    }

    func preparePreviewOfFile(at url: URL, completionHandler: @escaping (Error?) -> Void) {
        _ = view
        cancelCurrent()
        let id = requestID
        preparationStartedAt = ProcessInfo.processInfo.systemUptime
        completion = completionHandler
        preferredContentSize = Self.readingSize
        contentsButton.isHidden = false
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
                self.log.info("Prepared \(prepared.chapterCount, privacy: .public) chapters (\(prepared.unreadableChapterCount, privacy: .public) unreadable) in \(prepared.metrics.totalSeconds, privacy: .public)s")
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
        let id = requestID
        // Keep the standalone HTML disclosure intact. Only the hosted preview
        // uses a native trigger, avoiding WebKit's remote mouse-event path.
        webView.evaluateJavaScript("""
        (() => {
          const details = document.getElementById('book-contents');
          if (!details) return false;
          const style = document.createElement('style');
          style.textContent = '#book-contents > summary { display: none; } #book-contents:not([open]) { display: none; }';
          document.head.appendChild(style);
          details.open = false;
          return true;
        })()
        """, in: nil, in: .defaultClient) { [weak self] result in
            guard let self, self.requestID == id, navigation === self.navigation else { return }
            guard case .success(let configured) = result, configured as? Bool == true else {
                self.fail(EPUBParseError.malformedChapter)
                return
            }
            self.contentsReady = true
            self.contentsButton.isEnabled = true
            self.webView.isHidden = false
            self.progress.stopAnimation(nil)
            self.progress.isHidden = true
            self.status.isHidden = true
            let elapsed = ProcessInfo.processInfo.systemUptime - self.preparationStartedAt
            self.log.info("Preview loaded at \(self.webView.frame.width, privacy: .public)×\(self.webView.frame.height, privacy: .public) after \(elapsed, privacy: .public)s")
            self.finish(nil)
        }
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
        if url.fragment == "book-contents", contentsReady {
            // The footer must reveal the hidden outline before its fragment
            // navigation scrolls to it.
            setContents(open: true, reveal: false) { success in
                decisionHandler(success ? .allow : .cancel)
            }
        } else {
            decisionHandler(.allow)
        }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        cancelCurrent()
    }

    @objc private func toggleContents(_ sender: NSButton) {
        setContents(open: sender.state == .on, reveal: true)
    }

    private func updateContentsButton() {
        contentsButton.state = contentsOpen ? .on : .off
        contentsButton.image = NSImage(systemSymbolName: contentsOpen ? "chevron.down" : "chevron.right",
                                       accessibilityDescription: nil)
    }

    private func setContents(open: Bool, reveal: Bool, completion: ((Bool) -> Void)? = nil) {
        guard contentsReady else { completion?(false); return }
        let previous = contentsOpen
        contentsOpen = open
        updateContentsButton()
        let id = requestID
        let revision = UUID()
        contentsRevision = revision
        let started = ProcessInfo.processInfo.systemUptime
        // Only app-owned code runs, in an isolated world. Arguments are passed
        // as data; publisher JavaScript stays disabled.
        webView.callAsyncJavaScript("""
        const details = document.getElementById('book-contents');
        if (!details) return false;
        details.open = open;
        if (open && reveal) details.scrollIntoView({block: 'start'});
        void details.offsetHeight;
        return details.open === open;
        """, arguments: ["open": open, "reveal": reveal], in: nil, in: .defaultClient) { [weak self] result in
            guard let self, self.requestID == id, self.contentsRevision == revision else {
                completion?(false)
                return
            }
            let success: Bool
            if case .success(let value) = result { success = value as? Bool == true }
            else { success = false }
            if !success {
                self.contentsOpen = previous
                self.updateContentsButton()
            }
            let elapsed = (ProcessInfo.processInfo.systemUptime - started) * 1_000
            self.log.info("Contents update completed after \(elapsed, privacy: .public) ms; success=\(success, privacy: .public)")
            completion?(success)
        }
    }

    private func resetContents() {
        contentsRevision = UUID()
        contentsReady = false
        contentsOpen = false
        contentsButton.isEnabled = false
        updateContentsButton()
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
        resetContents()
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
        if error is EPUBParseError {
            // Quick Look replaces this view with a generic icon when it receives
            // an error, so report success to keep the reason on screen.
            contentsButton.isHidden = true
            preferredContentSize = Self.messageSize
            finish(nil)
        } else {
            finish(error)
        }
    }

    private func cancelCurrent() {
        resetContents()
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
        worker?.cancel()
        preparation?.cancel()
        timeout?.cancel()
        preview?.cleanup()
    }
}
