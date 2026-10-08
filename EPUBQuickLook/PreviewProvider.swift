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

// Quick Look documents this callback as main-thread-only, but its Objective-C
// protocol has no actor annotation. The conformance preserves AppKit isolation.
@MainActor
final class PreviewProvider: NSViewController, @preconcurrency QLPreviewingController, WKNavigationDelegate {
    private var webView: WKWebView!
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
        webView = PreviewWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.isHidden = true
        // Quick Look hosts this view remotely and can use its initial frame.
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 1_100))
        root.autoresizingMask = [.width, .height]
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
            webView.topAnchor.constraint(equalTo: root.topAnchor),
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
