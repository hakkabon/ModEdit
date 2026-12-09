import ModEditCore
import SwiftUI
import WebKit
import AppKit

/// Live preview of the document, rendered by a format's `PreviewRenderer`.
///
/// Security: the previewed text is untrusted (it is whatever file the user
/// opened), so the web view runs with **JavaScript disabled**, a
/// **non-persistent data store**, and **navigation blocked**. Links open in the
/// default browser instead of replacing the preview.
struct PreviewPane: NSViewRepresentable {
    /// Above this many UTF-16 units the preview refuses to copy and render the
    /// document. Editing large files must not be starved by a debounced render.
    static let maximumSourceLength = PreviewLimits.maximumSourceLength

    let renderer: any PreviewRenderer
    let revision: UInt64
    let source: @MainActor () -> String?
    /// Document directory used to resolve relative images, styles and fonts.
    /// `nil` for untitled documents, which keeps those resources inert.
    var baseURL: URL?
    /// Caret line the preview should follow, when the format emits source
    /// anchors. `nil` leaves the preview's scroll position alone.
    var scrollRequest: PreviewScrollRequest?
    /// Whether this format's preview HTML carries `data-source-line` anchors.
    /// Untrusted HTML must never be interpreted as source positions.
    var synchronizesScroll = false
    /// Called when the user scrolls the preview to another source block.
    var onScrollToLine: (Int) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = PreviewWebViewConfiguration.make()
        configuration.userContentController.add(
            context.coordinator, name: PreviewScrollBridge.messageHandlerName)
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        webView.underPageBackgroundColor = .textBackgroundColor
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.track(webView)
        context.coordinator.updateConfiguration(
            synchronizesScroll: synchronizesScroll,
            scrollRequest: scrollRequest,
            baseURL: baseURL,
            onScrollToLine: onScrollToLine)
        context.coordinator.render(revision: revision, source: source,
                                   with: renderer, into: webView)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        private var task: Task<Void, Never>?
        private struct Request: Equatable {
            let revision: UInt64
            let renderer: ObjectIdentifier
            let baseURL: URL?
        }
        private var requested: Request?
        private var pending: (navigation: WKNavigation, html: String, baseURL: URL?)?
        private var retry: (() -> Void)?
        private var retryButton: NSButton?
        private var lastHTML: String?
        private var lastBaseURL: URL?
        private var initialBaseNavigation: URL?
        private var pendingScrollY: Double = 0

        private var synchronizesScroll = false
        private var baseURL: URL?
        private var latestScrollRequest: PreviewScrollRequest?
        private var appliedScrollRequestID: UInt64 = 0
        private var pageReady = false
        private var onScrollToLine: (Int) -> Void = { _ in }

        deinit { task?.cancel() }

        func track(_ webView: WKWebView) {
            activeWebView = webView
        }

        func updateConfiguration(synchronizesScroll: Bool,
                                 scrollRequest: PreviewScrollRequest?,
                                 baseURL: URL?,
                                 onScrollToLine: @escaping (Int) -> Void) {
            self.synchronizesScroll = synchronizesScroll
            self.baseURL = baseURL
            self.onScrollToLine = onScrollToLine
            if synchronizesScroll {
                latestScrollRequest = scrollRequest
                applyPendingScrollIfReady()
            } else {
                latestScrollRequest = nil
            }
        }

        /// Debounced render. Skips identical output and restores the scroll
        /// position afterwards (reloading used to jump the preview to the top
        /// on every keystroke).
        ///
        /// The source snapshot and all `WKWebView` calls stay on the main
        /// actor; the HTML transformation runs on a detached task so a large
        /// document cannot block typing.
        func render(revision: UInt64,
                    source: @escaping @MainActor () -> String?,
                    with renderer: any PreviewRenderer,
                    into webView: WKWebView) {
            let key = Request(revision: revision, renderer: ObjectIdentifier(type(of: renderer)), baseURL: baseURL)
            guard requested != key else { return }
            let debounce = requested?.renderer == key.renderer && requested?.baseURL == key.baseURL
            requested = key
            retryButton?.removeFromSuperview()
            retryButton = nil
            retry = { [weak self, weak webView] in
                guard let self, let webView else { return }
                self.requested = nil
                self.render(revision: revision, source: source, with: renderer, into: webView)
            }
            task?.cancel()
            task = Task { [weak self, weak webView] in
                if debounce { try? await Task.sleep(for: .milliseconds(250)) }
                guard !Task.isCancelled else { return }
                let html: String
                do {
                    if let text = source() {
                        html = try await PreviewRendering.renderHTML(from: text, baseURL: key.baseURL,
                                                                    with: renderer)
                    } else {
                        html = PreviewPage.wrap(body: "<p>Live preview is disabled for documents larger than \(PreviewPane.maximumSourceLength / 1_024 / 1_024) MB.</p>")
                    }
                } catch {
                    html = PreviewPage.wrap(body: "<pre>\(HTMLEscaping.escape("Preview failed: \(error)"))</pre>")
                }
                guard !Task.isCancelled, let self, let webView else { return }
                if self.pageReady && html == self.lastHTML && key.baseURL == self.lastBaseURL { return }
                await self.load(html, baseURL: key.baseURL, into: webView)
            }
        }

        private func load(_ html: String, baseURL: URL?, into webView: WKWebView) async {
            // A reload discards the installed bridge and the old source-line
            // anchors. Reapply the current caret position once the new page
            // finishes loading.
            appliedScrollRequestID = 0

            // App-injected scripts still work with page JavaScript disabled.
            let value = pageReady ? try? await webView.evaluateJavaScript("window.scrollY") : nil
            guard !Task.isCancelled else { return }
            pageReady = false
            pendingScrollY = (value as? Double) ?? 0
            initialBaseNavigation = baseURL
            guard let navigation = webView.loadHTMLString(html, baseURL: baseURL) else {
                showFailure(in: webView)
                return
            }
            pending = (navigation, html, baseURL)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let pending, pending.navigation === navigation else { return }
            initialBaseNavigation = nil
            lastHTML = pending.html
            lastBaseURL = pending.baseURL
            self.pending = nil
            retryButton?.removeFromSuperview()
            retryButton = nil
            pageReady = true
            if synchronizesScroll {
                // Page JavaScript is disabled, but app-injected scripts run.
                // Install the bridge after every load (the page replaces it),
                // then apply the caret position once the function exists.
                webView.evaluateJavaScript(
                    PreviewScrollBridge.installScript
                ) { [weak self, weak webView] _, _ in
                    guard let self, let webView else { return }
                    Task { @MainActor in
                        self.activeWebView = webView
                        self.applyPendingScrollIfReady()
                    }
                }
                return
            }
            guard pendingScrollY > 0 else { return }
            webView.evaluateJavaScript("window.scrollTo(0, \(pendingScrollY))",
                                       completionHandler: nil)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if pending?.navigation === navigation { showFailure(in: webView) }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if pending?.navigation === navigation { showFailure(in: webView) }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            showFailure(in: webView)
        }

        private func showFailure(in webView: WKWebView) {
            initialBaseNavigation = nil
            pending = nil
            pageReady = false
            guard retryButton == nil else { return }
            let button = NSButton(title: "Preview unavailable — Retry", target: self, action: #selector(retryLoad))
            button.translatesAutoresizingMaskIntoConstraints = false
            webView.addSubview(button)
            NSLayoutConstraint.activate([
                button.centerXAnchor.constraint(equalTo: webView.centerXAnchor),
                button.centerYAnchor.constraint(equalTo: webView.centerYAnchor)
            ])
            retryButton = button
        }

        @objc private func retryLoad() { retry?() }

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            // A saved document's app-initiated HTML load can present the local
            // base directory as its main-frame request. Consume this permission
            // once, before document content can initiate another navigation.
            if navigationAction.targetFrame?.isMainFrame == true {
                let expected = initialBaseNavigation
                initialBaseNavigation = nil
                if let expected, expected.isFileURL, navigationAction.navigationType == .other,
                   navigationAction.request.url == expected {
                    return .allow
                }
            }
            let action = PreviewNavigationPolicy.action(
                for: navigationAction.request.url,
                isLinkActivated: navigationAction.navigationType == .linkActivated)

            switch action {
            case .allow:
                return .allow
            case .cancel:
                return .cancel
            case .openExternally(let url):
                NSWorkspace.shared.open(url)
                return .cancel
            }
        }

        private func applyPendingScrollIfReady() {
            guard synchronizesScroll,
                  pageReady,
                  let request = latestScrollRequest,
                  request.id != appliedScrollRequestID else { return }
            appliedScrollRequestID = request.id
            // The coordinator does not hold the web view strongly; the
            // navigation delegate receives it for loads, so use the delegate
            // callback's view via the next user scroll instead. The caller
            // stores the web view weakly for this path.
            guard let webView = activeWebView else { return }
            webView.evaluateJavaScript(
                PreviewScrollBridge.scrollScript(toLine: request.line),
                completionHandler: nil)
        }

        /// The most recently updated web view. SwiftUI keeps one representable
        /// per pane; a weak reference avoids retaining a torn-down view.
        private weak var activeWebView: WKWebView?

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard synchronizesScroll,
                  message.name == PreviewScrollBridge.messageHandlerName,
                  let line = PreviewScrollBridge.line(fromMessageBody: message.body)
            else { return }
            onScrollToLine(line)
        }
    }
}
