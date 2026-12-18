import MarkdownRendering
import ModEditCore
import Foundation
import LaTeXRendering

/// Runs a renderer away from the main actor.
///
/// Rendering is pure (no AppKit or WebKit types), but on a multi-megabyte
/// document it can take long enough to drop frames while typing. The preview
/// snapshots its source on the main actor, hands the immutable `String` to a
/// detached task, and only touches `WKWebView` again when the HTML is ready.
///
/// A detached task does not inherit actor isolation, and cancellation is
/// forwarded so a superseded render can stop when the renderer observes it.
enum PreviewRendering {
    static func renderHTML(from source: String,
                           baseURL: URL? = nil,
                           with renderer: any PreviewRenderer) async throws -> String {
        let task = Task.detached(priority: .userInitiated) {
            try await renderer.renderHTML(from: source, baseURL: baseURL)
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}

/// Markdown preview: converts with `MarkdownHTML` and wraps in the shared page.
struct MarkdownPreviewRenderer: PreviewRenderer {
    func renderHTML(from source: String) async throws -> String {
        try await renderHTML(from: source, baseURL: nil)
    }

    func renderHTML(from source: String, baseURL: URL?) async throws -> String {
        PreviewPage.wrap(body: MarkdownHTML.render(source,
                                                   sourceAnchors: true,
                                                   baseURL: baseURL))
    }
}

/// Hosts the kit-owned HTML conversion inside the editor's shared page policy.
struct LaTeXPreviewRenderer: PreviewRenderer {
    /// One incremental parser for the lifetime of this renderer, which the
    /// editor keeps for as long as the document is open.
    private let session = LaTeXPreviewSession()

    func renderHTML(from source: String) async throws -> String {
        guard let syntax = try? await session.syntax(for: source) else {
            return PreviewPage.wrap(body: HTMLEscaping.escape(source))
        }
        return PreviewPage.wrap(body: LaTeXHTML.render(source, syntax: syntax))
    }
}

/// HTML preview: shows the user's own page as written, inside the same
/// hardening shell as the generated previews.
///
/// The preview web view disables JavaScript, uses a non-persistent data store
/// and blocks non-initial navigation (see `PreviewPane`). The injected
/// Content-Security-Policy additionally blocks scripts, frames and remote
/// subresources. Relative resources (images, stylesheets, fonts) resolve
/// against the document directory because the pane loads the page with that
/// directory as its base URL.
struct HTMLPreviewRenderer: PreviewRenderer {
    func renderHTML(from source: String) async throws -> String {
        PreviewPage.hardenHTMLDocument(source)
    }
}
