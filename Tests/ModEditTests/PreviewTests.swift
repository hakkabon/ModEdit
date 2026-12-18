import Darwin
import Foundation
import Testing
import MarkdownRendering
import LaTeXRendering
@testable import ModEditCore
@testable import ModEditAppKit

@Suite("HTMLEscaping")
struct HTMLEscapingTests {
    @Test func escapesAllSpecialCharacters() {
        #expect(HTMLEscaping.escape("a<b>&\"'") == "a&lt;b&gt;&amp;&quot;&#39;")
    }
}

@Suite("Preview page")
struct PreviewPageTests {

    @Test func localResourcesAreAllowedWithoutRemoteLoads() {
        let policy = PreviewPage.contentSecurityPolicy
        #expect(policy.contains("script-src 'none'"))
        #expect(policy.contains("style-src 'unsafe-inline' file:"))
        #expect(policy.contains("img-src data: file:"))
        #expect(policy.contains("font-src data: file:"))
        #expect(policy.contains("media-src data: file:"))
        #expect(policy.contains("connect-src 'none'"))
        #expect(policy.contains("frame-src 'none'"))
        #expect(policy.contains("base-uri 'none'"))
        #expect(!policy.contains("http:"))
        #expect(!policy.contains("https:"))
    }

    @Test func imagesFitThePreviewWidth() {
        let html = PreviewPage.wrap(body: "<p>x</p>")
        #expect(html.contains("img { max-width: 100%; height: auto; }"))
    }
}

@Suite("Preview scroll bridge")
struct PreviewScrollBridgeTests {

    @Test func markdownPreviewsOptIntoSourceMapping() {
        #expect(MarkdownFormat().supportsPreviewSourceMapping)
        #expect(!HTMLFormat().supportsPreviewSourceMapping)
        #expect(!LaTeXFormat().supportsPreviewSourceMapping)
    }

    @Test func installScriptReportsScrollsAndDefinesTheScrollFunction() {
        let script = PreviewScrollBridge.installScript
        #expect(script.contains("data-source-line"))
        #expect(script.contains(PreviewScrollBridge.messageHandlerName))
        #expect(script.contains("window.modEditScrollToLine"))
        #expect(script.contains("suppress"))
    }

    @Test func scrollScriptClampsToTheFirstLine() {
        #expect(PreviewScrollBridge.scrollScript(toLine: 0)
            .contains("modEditScrollToLine(1)"))
        #expect(PreviewScrollBridge.scrollScript(toLine: 42)
            .contains("modEditScrollToLine(42)"))
    }

    @Test func messageBodiesDecodeIntegersAndNumbers() {
        #expect(PreviewScrollBridge.line(fromMessageBody: ["line": 7]) == 7)
        #expect(PreviewScrollBridge.line(fromMessageBody: ["line": NSNumber(value: 9)]) == 9)
        #expect(PreviewScrollBridge.line(fromMessageBody: ["other": 7]) == nil)
        #expect(PreviewScrollBridge.line(fromMessageBody: "7") == nil)
    }
}

@Suite("HTML preview")
struct HTMLPreviewTests {

    @Test func injectsPolicyIntoAnExistingHead() async throws {
        let source = "<!DOCTYPE html><html><head><title>T</title></head><body><p>x</p></body></html>"
        let html = try await HTMLPreviewRenderer().renderHTML(from: source)

        #expect(html.contains("<head><meta http-equiv=\"Content-Security-Policy\""))
        #expect(html.contains("default-src 'none'"))
        #expect(html.contains("form-action 'none'"))
        #expect(html.contains("color-scheme: light dark"))
        #expect(html.contains("<title>T</title>"))
        #expect(html.contains("<p>x</p>"))
    }

    @Test func addsAHeadWhenTheDocumentOnlyHasHTML() async throws {
        let source = "<html><body><p>x</p></body></html>"
        let html = try await HTMLPreviewRenderer().renderHTML(from: source)

        #expect(html.contains("<html><head><meta http-equiv=\"Content-Security-Policy\""))
        #expect(html.contains("<p>x</p>"))
    }

    @Test func preservesADoctypeWhenThereIsNoHTMLOrHeadTag() async throws {
        let source = "<!DOCTYPE html><body><p>x</p></body>"
        let html = try await HTMLPreviewRenderer().renderHTML(from: source)

        #expect(html.hasPrefix("<!DOCTYPE html><meta http-equiv=\"Content-Security-Policy\""))
        #expect(html.contains("<body><p>x</p></body>"))
    }

    @Test func putsPolicyBeforeAFragment() async throws {
        let source = "<p>x</p>"
        let html = try await HTMLPreviewRenderer().renderHTML(from: source)

        #expect(html.hasPrefix("<meta http-equiv=\"Content-Security-Policy\""))
        #expect(html.hasSuffix(source))
    }
}

@Suite("Preview source limit")
struct PreviewSourceLimitTests {

    @Test func previewSnapshotsRefuseDocumentsOverTheLimit() {
        let document = EditorDocument()
        document.setText("12345")

        #expect(document.textLength == 5)
        #expect(document.textSnapshot(upTo: 5) == "12345")
        #expect(document.textSnapshot(upTo: 4) == nil)
    }
}

@Suite("Preview navigation")
struct PreviewNavigationTests {

    @Test func safeLinksOpenExternally() {
        for string in ["https://example.com/a", "http://example.com", "mailto:user@example.com"] {
            let url = URL(string: string)!
            #expect(PreviewNavigationPolicy.action(for: url, isLinkActivated: true)
                == .openExternally(url))
        }
    }

    @Test func unsafeLinksAreCancelled() {
        for string in ["javascript:alert(1)", "file:///etc/passwd", "data:text/html,hello"] {
            let url = URL(string: string)!
            #expect(PreviewNavigationPolicy.action(for: url, isLinkActivated: true) == .cancel)
        }
    }

    @Test func onlyTheInitialAboutBlankLoadIsAllowed() {
        #expect(PreviewNavigationPolicy.action(for: URL(string: "about:blank"),
                                               isLinkActivated: false) == .allow)
        #expect(PreviewNavigationPolicy.action(for: URL(string: "https://example.com"),
                                               isLinkActivated: false) == .cancel)
        #expect(PreviewNavigationPolicy.action(for: URL(string: "data:text/html,hello"),
                                               isLinkActivated: false) == .cancel)
    }
}

@Suite("Preview rendering")
struct PreviewRenderingTests {

    @MainActor
    @Test func renderersRunOffTheMainActor() async throws {
        let probe = ThreadProbe()
        let html = try await PreviewRendering.renderHTML(
            from: "# Title",
            with: OffMainProbeRenderer(probe: probe))

        #expect(html == "<p># Title</p>")
        #expect(probe.observedMainThread == false)
    }

    @Test func helperProducesTheSameHTMLAsDirectRendering() async throws {
        let direct = try await MarkdownPreviewRenderer().renderHTML(from: "# Title")
        let helper = try await PreviewRendering.renderHTML(from: "# Title",
                                                           with: MarkdownPreviewRenderer())
        #expect(helper == direct)
    }

    @Test func markdownPreviewUsesTheSharedProjection() async throws {
        let source = """
            Title
            =====

            | a | b |
            |---|---|
            | 1 | 2 |
            """
        let html = try await MarkdownPreviewRenderer().renderHTML(from: source)

        #expect(html.contains("<h1 data-source-line=\"1\">Title</h1>"))
        #expect(html.contains("<table data-source-line=\"4\">"))
        #expect(html.contains("<th>a</th><th>b</th>"))
    }

    @Test func helperForwardsTheDocumentDirectory() async throws {
        let baseURL = URL(fileURLWithPath: "/tmp/docs", isDirectory: true)
        let probe = BaseURLProbe()

        _ = try await PreviewRendering.renderHTML(
            from: "x", baseURL: baseURL, with: BaseURLProbeRenderer(probe: probe))

        #expect(probe.observedBaseURL == baseURL)
    }

    @Test func markdownPreviewResolvesImagesThroughTheDocumentDirectory() async throws {
        let baseURL = URL(fileURLWithPath: "/tmp/docs", isDirectory: true)
        let html = try await MarkdownPreviewRenderer().renderHTML(
            from: "![alt](pic.png)", baseURL: baseURL)

        #expect(html.contains("<img src=\"pic.png\" alt=\"alt\">"))
        #expect(html.contains("img-src data: file:"))
    }

    @Test func renderersUseTheBaseURLLessDefault() async throws {
        let html = try await HTMLPreviewRenderer().renderHTML(
            from: "<p>x</p>", baseURL: URL(fileURLWithPath: "/tmp/docs"))

        #expect(html.contains("<p>x</p>"))
        #expect(!html.contains("file:///tmp/docs"))
    }
}

/// Records which thread a renderer observed, without assuming the test runs
/// serially.
private final class ThreadProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var mainThread: Bool?

    func record(isMainThread: Bool) {
        lock.lock()
        mainThread = isMainThread
        lock.unlock()
    }

    var observedMainThread: Bool? {
        lock.lock()
        defer { lock.unlock() }
        return mainThread
    }
}

private struct OffMainProbeRenderer: PreviewRenderer {
    let probe: ThreadProbe

    func renderHTML(from source: String) async throws -> String {
        // `Thread.isMainThread` is unavailable in async contexts, so ask the
        // pthread API directly.
        probe.record(isMainThread: pthread_main_np() != 0)
        return "<p>\(HTMLEscaping.escape(source))</p>"
    }
}

/// Records the document directory a renderer received.
private final class BaseURLProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var baseURL: URL?

    func record(_ url: URL?) {
        lock.lock()
        baseURL = url
        lock.unlock()
    }

    var observedBaseURL: URL? {
        lock.lock()
        defer { lock.unlock() }
        return baseURL
    }
}

private struct BaseURLProbeRenderer: PreviewRenderer {
    let probe: BaseURLProbe

    func renderHTML(from source: String) async throws -> String {
        "<p>default</p>"
    }

    func renderHTML(from source: String, baseURL: URL?) async throws -> String {
        probe.record(baseURL)
        return "<p>\(baseURL?.lastPathComponent ?? "none")</p>"
    }
}

@Suite("Markdown rendering host")
struct MarkdownRenderingHostTests {
    @Test func wrapsKitOutputWithSourceAnchorsAndPagePolicy() async throws {
        let source = "# Heading\n\n**bold** $x^2$ ![alt](image.png)"
        let base = URL(fileURLWithPath: "/tmp/docs", isDirectory: true)
        let html = try await MarkdownPreviewRenderer().renderHTML(from: source, baseURL: base)
        #expect(html == PreviewPage.wrap(body: MarkdownHTML.render(source, sourceAnchors: true, baseURL: base)))
        #expect(html.contains(PreviewPage.contentSecurityPolicy))
        #expect(html.contains("data-source-line=\"1\""))
        #expect(html.contains("<msup>"))
        #expect(html.contains("<img "))
    }
}
