import AppKit
import Testing
import UniformTypeIdentifiers
import WebKit
@testable import ModEditCore
@testable import ModEditAppKit

@Suite("Live preview window", .serialized)
@MainActor
struct LivePreviewWindowTests {
    @Test(arguments: ["html", "tex"])
    func savedDocumentDisplaysTextAndEdits(_ ext: String) async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        let source = ext == "html" ? "<p>Initial paragraph</p>" : #"\textbf{Initial paragraph}"#
        try source.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let document = ModEditDocument()
        document.fileURL = url
        try document.read(from: url, ofType: (ext == "html" ? UTType.html : .latex).identifier)
        document.makeWindowControllers()
        let controller = try #require(document.windowControllers.first as? ModEditWindowController)
        let window = try #require(controller.window)
        defer {
            document.updateChangeCount(.changeCleared)
            window.close()
        }
        controller.showWindow(nil)
        let root = try #require(window.contentView)
        root.layoutSubtreeIfNeeded()
        let web = try #require(descendant(WKWebView.self, in: root))
        let editor = try #require(descendant(EditorNSTextView.self, in: root))
        try await waitFor("Initial paragraph", in: web)
        editor.setSelectedRange((editor.string as NSString).range(of: "Initial"))
        editor.insertText("Updated", replacementRange: editor.selectedRange())
        try await waitFor("Updated paragraph", in: web)
        let coordinator = try #require(web.navigationDelegate as? PreviewPane.Coordinator)
        _ = try await web.evaluateJavaScript("document.body.textContent = ''")
        coordinator.webViewWebContentProcessDidTerminate(web)
        let retry = try #require(web.subviews.compactMap { $0 as? NSButton }.first)
        retry.performClick(nil)
        try await waitFor("Updated paragraph", in: web)
        #expect(retry.superview == nil)
    }

    @Test func supersededRenderFinishingLastKeepsTheCurrentPreview() async throws {
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 250),
                            configuration: PreviewWebViewConfiguration.make())
        let coordinator = PreviewPane.Coordinator()
        web.navigationDelegate = coordinator
        let renderer = DelayedPreviewRenderer()
        coordinator.render(revision: 1, source: { "older" }, with: renderer, into: web)
        for _ in 0..<200 {
            if await renderer.isWaiting { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let waiting = await renderer.isWaiting
        try #require(waiting)
        coordinator.render(revision: 2, source: { "newer" }, with: renderer, into: web)
        do {
            try await waitFor("newer", in: web)
        } catch {
            await renderer.release()
            throw error
        }
        await renderer.release()
        // Give the late result a chance to issue and finish a navigation.
        try await Task.sleep(for: .milliseconds(350))
        let body = try await web.evaluateJavaScript("document.body.innerText") as? String
        #expect(body?.trimmingCharacters(in: .whitespacesAndNewlines) == "newer")
    }

    func descendant<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        for child in view.subviews {
            if let match = descendant(type, in: child) { return match }
        }
        return nil
    }

    private func waitFor(_ text: String, in web: WKWebView) async throws {
        var body: String?
        // Measure opportunities to observe the DOM. Other AppKit tests can
        // occupy the main actor for longer than the preview's entire timeout
        // before WebKit has delivered even its first navigation callback.
        for _ in 0..<160 {
            body = try? await web.evaluateJavaScript("document.body.innerText") as? String
            if body?.trimmingCharacters(in: .whitespacesAndNewlines) == text { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        _ = try #require(body?.trimmingCharacters(in: .whitespacesAndNewlines) == text)
    }
}

/// Intentionally finishes the old render even after cancellation.
private actor DelayedPreviewRenderer: PreviewRenderer {
    private var continuation: CheckedContinuation<Void, Never>?
    var isWaiting: Bool { continuation != nil }

    func renderHTML(from source: String) async throws -> String {
        if source == "older" {
            await withCheckedContinuation { continuation = $0 }
        }
        return "<p>\(source)</p>"
    }

    func release() {
        continuation?.resume()
        continuation = nil
    }
}
