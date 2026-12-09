import ModEditCore
import AppKit
import WebKit

/// Renders preview HTML to paginated PDF in an offscreen web view.
///
/// Security matches the live preview: page JavaScript is disabled, the data
/// store is non-persistent, and non-initial navigations are cancelled. The
/// incoming HTML is always produced by a `PreviewRenderer`, so generated pages
/// carry the escaped body and user HTML carries the injected
/// Content-Security-Policy that blocks scripts, frames and remote subresources.
///
/// WebKit's `createPDF` captures a rectangle of the rendered page. The exporter
/// measures text-line and replaced-element boxes with an injected script
/// (evaluation still works when page JavaScript is disabled), moves page breaks
/// into the gaps between those boxes, captures each slice separately, and draws
/// the slices onto normal paper-sized pages. A box taller than a page is split
/// because there is no better break.
@MainActor
final class PreviewPDFExporter: NSObject, WKNavigationDelegate, PreviewPDFExporting {
    /// A page taller than this many paper pages is almost certainly an
    /// accidental export of a huge document; fail before allocating a giant
    /// PDF instead of producing thousands of pages.
    static let maximumPageCount = 500

    private var loadContinuation: CheckedContinuation<Void, any Error>?

    func pdfData(from html: String,
                 baseURL: URL?,
                 options: PreviewPDFOptions) async throws -> Data {
        let configuration = PreviewWebViewConfiguration.make()
        let contentSize = CGSize(width: options.contentWidth,
                                 height: options.contentHeight)
        let webView = WKWebView(
            frame: NSRect(origin: .zero, size: contentSize),
            configuration: configuration)
        webView.navigationDelegate = self

        try await load(html, baseURL: baseURL, into: webView)
        // The navigation callback fires before local images and fonts have
        // necessarily painted. A short settle avoids measuring and exporting
        // placeholders.
        try await Task.sleep(for: .milliseconds(100))

        let metrics = await measureContent(in: webView)
        let ranges: [ClosedRange<CGFloat>]
        if let metrics, metrics.height > 0 {
            ranges = PreviewPDFPagination.pageRanges(
                contentHeight: metrics.height,
                contentSpans: metrics.spans,
                pageContentHeight: options.contentHeight)
        } else {
            // Measurement is an enhancement, not a requirement. If the
            // injected script is unavailable, use the continuous capture's
            // height and evenly spaced pages.
            let continuous = try await createPDF(from: webView)
            let height = try continuousPageHeight(continuous)
            ranges = PreviewPDFPagination.pageRanges(
                contentHeight: height,
                contentSpans: [],
                pageContentHeight: options.contentHeight)
        }

        guard !ranges.isEmpty else { throw PreviewExportError.emptyPDF }
        guard ranges.count <= Self.maximumPageCount else {
            throw PreviewExportError.tooManyPages
        }

        var slices: [Data] = []
        slices.reserveCapacity(ranges.count)
        for range in ranges {
            let height = range.upperBound - range.lowerBound
            guard height > 0 else { continue }
            let rect = CGRect(x: 0,
                              y: range.lowerBound,
                              width: options.contentWidth,
                              height: height)
            slices.append(try await createPDF(from: webView, rect: rect))
        }
        return try compose(slices, options: options)
    }

    private func load(_ html: String,
                      baseURL: URL?,
                      into webView: WKWebView) async throws {
        try await withCheckedThrowingContinuation { continuation in
            loadContinuation = continuation
            webView.loadHTMLString(html, baseURL: baseURL)
        }
    }

    private func createPDF(from webView: WKWebView) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            webView.createPDF(configuration: WKPDFConfiguration()) { result in
                continuation.resume(with: result)
            }
        }
    }

    private func createPDF(from webView: WKWebView,
                           rect: CGRect) async throws -> Data {
        let configuration = WKPDFConfiguration()
        configuration.rect = rect
        return try await withCheckedThrowingContinuation { continuation in
            webView.createPDF(configuration: configuration) { result in
                continuation.resume(with: result)
            }
        }
    }

    private func continuousPageHeight(_ data: Data) throws -> CGFloat {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider),
              let page = document.page(at: 1)
        else { throw PreviewExportError.emptyPDF }
        let height = page.getBoxRect(.mediaBox).height
        guard height > 0 else { throw PreviewExportError.emptyPDF }
        return height
    }

    // MARK: Measurement

    /// Returns the rendered height and the boxes that should not be split.
    ///
    /// `evaluateJavaScript` still runs when `allowsContentJavaScript` is false;
    /// page scripts remain blocked, so this does not execute document code.
    /// A failure is non-fatal: the exporter falls back to evenly spaced breaks.
    private func measureContent(in webView: WKWebView) async -> PreviewPDFContentMetrics? {
        await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(Self.measurementScript) { result, error in
                guard error == nil,
                      let dictionary = result as? [String: Any],
                      let height = Self.number(dictionary["height"])
                else {
                    continuation.resume(returning: nil)
                    return
                }
                let spans = (dictionary["bounds"] as? [Any])?
                    .compactMap(Self.span(from:)) ?? []
                continuation.resume(returning: PreviewPDFContentMetrics(
                    height: CGFloat(height), spans: spans))
            }
        }
    }

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        return nil
    }

    private static func span(from value: Any) -> PreviewPDFContentSpan? {
        guard let pair = value as? [Any], pair.count == 2,
              let top = number(pair[0]), let bottom = number(pair[1]),
              top.isFinite, bottom.isFinite, bottom > top
        else { return nil }
        return PreviewPDFContentSpan(top: CGFloat(top), bottom: CGFloat(bottom))
    }

    /// Runs inside the offscreen web view. It only reads layout and never
    /// inserts markup, so document text cannot become executable code.
    private static let measurementScript = """
        (() => {
          const bounds = [];
          const limit = 20000;
          const add = (top, bottom) => {
            if (bounds.length < limit && bottom > top) bounds.push([top, bottom]);
          };
          const offsetY = window.scrollY || 0;
          if (document.body) {
            const walker = document.createTreeWalker(
              document.body, NodeFilter.SHOW_TEXT);
            while (walker.nextNode()) {
              const node = walker.currentNode;
              if (!node.textContent || !node.textContent.trim()) continue;
              const range = document.createRange();
              range.selectNodeContents(node);
              for (const rect of range.getClientRects()) {
                if (rect.width > 0 && rect.height > 0) {
                  add(rect.top + offsetY, rect.bottom + offsetY);
                }
              }
            }
            const replaced = document.body.querySelectorAll(
              'img,svg,canvas,video,table,pre,blockquote,hr');
            for (const element of replaced) {
              const rect = element.getBoundingClientRect();
              if (rect.width > 0 && rect.height > 0) {
                add(rect.top + offsetY, rect.bottom + offsetY);
              }
            }
          }
          return {
            height: document.documentElement
              ? document.documentElement.scrollHeight : 0,
            bounds
          };
        })()
        """

    // MARK: Composition

    private func compose(_ slices: [Data],
                         options: PreviewPDFOptions) throws -> Data {
        guard !slices.isEmpty else { throw PreviewExportError.emptyPDF }

        let output = NSMutableData()
        var mediaBox = options.pageRect
        let metadata: CFDictionary = [
            kCGPDFContextCreator as String: "ModEdit",
            kCGPDFContextTitle as String: "ModEdit preview export"
        ] as CFDictionary
        guard let consumer = CGDataConsumer(data: output as CFMutableData),
              let context = CGContext(consumer: consumer,
                                      mediaBox: &mediaBox,
                                      metadata)
        else { throw PreviewExportError.pdfCompositionFailed }

        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.interpolationQuality = .high

        let margin = options.margin.points
        for data in slices {
            guard let provider = CGDataProvider(data: data as CFData),
                  let document = CGPDFDocument(provider),
                  let page = document.page(at: 1)
            else { throw PreviewExportError.emptyPDF }
            let source = page.getBoxRect(.mediaBox)
            guard source.height > 0 else { continue }

            let height = min(source.height, options.contentHeight)
            let width = min(source.width, options.contentWidth)
            let destination = CGRect(
                x: margin,
                y: options.pageRect.height - margin - height,
                width: width,
                height: height)

            context.beginPDFPage(nil)
            context.saveGState()
            context.clip(to: destination)
            context.translateBy(x: destination.minX, y: destination.minY)
            context.drawPDFPage(page)
            context.restoreGState()
            context.endPDFPage()
        }
        context.closePDF()

        guard !output.isEmpty else { throw PreviewExportError.emptyPDF }
        return output as Data
    }

    // MARK: Navigation

    private func finishLoading(_ result: Result<Void, any Error>) {
        guard let continuation = loadContinuation else { return }
        loadContinuation = nil
        continuation.resume(with: result)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishLoading(.success(()))
    }

    func webView(_ webView: WKWebView,
                 didFail navigation: WKNavigation!,
                 withError error: any Error) {
        finishLoading(.failure(error))
    }

    func webView(_ webView: WKWebView,
                 didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: any Error) {
        finishLoading(.failure(error))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finishLoading(.failure(PreviewExportError.webContentTerminated))
    }

    /// The live preview never lets the page navigate away from the loaded
    /// document. Export uses the same policy and never opens links externally.
    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        switch PreviewNavigationPolicy.action(
            for: navigationAction.request.url,
            isLinkActivated: navigationAction.navigationType == .linkActivated) {
        case .allow:
            return .allow
        case .cancel, .openExternally:
            return .cancel
        }
    }
}
