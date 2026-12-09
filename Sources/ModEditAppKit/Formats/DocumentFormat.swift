import ModEditCore
import Foundation
import UniformTypeIdentifiers

/// Describes one kind of text file: how to recognise it, how to colour it and
/// how to preview it.
///
/// A format is a small, immutable, `Sendable` value. It contains **no AppKit
/// types**: syntax colouring is described semantically (`HighlightRule` ->
/// `TokenKind`) and mapped to fonts and colours by `EditorTheme`. That keeps
/// formats trivially unit-testable and makes themes (dark mode, user themes) a
/// one-place change.
///
/// To add a format: create a conforming type and include it in the
/// `FormatRegistry` you hand to the editor. The app uses
/// `FormatRegistry.standard`; tests can supply their own.
protocol DocumentFormat: Sendable {
    /// Stable identifier (used for selection and persistence).
    var id: String { get }
    /// Name shown in the UI.
    var displayName: String { get }
    /// Uniform type identifiers this format handles.
    var contentTypes: [UTType] { get }
    /// Declared identifiers plus any system aliases accepted when reading.
    /// UTType can canonicalize an imported identifier to another app's alias.
    var contentTypeIdentifiers: [String] { get }
    /// File extensions typically used by this format.
    var fileExtensions: [String] { get }

    /// Syntax-colouring rules, **lowest priority first**: when two rules match
    /// the same characters the *later* rule's attributes win. List broad,
    /// structural rules first and "opaque" ones (comments, code spans) last.
    var highlightRules: [HighlightRule] { get }

    /// A state machine for syntax whose meaning crosses line boundaries, or
    /// `nil` when the regex rules are enough.
    var scanner: (any StatefulScanner)? { get }

    /// Use the language kit's revision-checked tokens instead of maintaining
    /// a second lexical definition in the editor.
    var usesProviderHighlighting: Bool { get }

    var supportsPreview: Bool { get }

    /// Whether the editor can project this format's rendered text in place.
    ///
    /// Formats that do not opt in keep the plain source presentation even when
    /// the rendered-editing toggle is on.
    var supportsRenderedEditing: Bool { get }

    /// Whether the preview HTML carries one-based `data-source-line` anchors.
    ///
    /// Preview scroll synchronisation is only safe when the anchors come from
    /// the renderer: a hand-written HTML document might use the same attribute
    /// for unrelated content.
    var supportsPreviewSourceMapping: Bool { get }

    /// An HTML renderer for formats displayed in the web preview.
    func makePreviewRenderer() -> (any PreviewRenderer)?
}

extension DocumentFormat {
    var contentTypeIdentifiers: [String] { contentTypes.map(\.identifier) }
    var usesProviderHighlighting: Bool { false }
    var supportsPreview: Bool { makePreviewRenderer() != nil }
    var supportsRenderedEditing: Bool { false }
    var supportsPreviewSourceMapping: Bool { false }
    var scanner: (any StatefulScanner)? { nil }
}

/// Turns document source into an HTML page for the preview pane.
protocol PreviewRenderer: Sendable {
    /// Renders without a document location. Relative resources generally cannot
    /// resolve in this form.
    func renderHTML(from source: String) async throws -> String

    /// Renders with the directory of the document being previewed.
    ///
    /// The pane also gives this directory to `WKWebView` as its base URL, so
    /// relative resources that the renderer emits resolve locally. Renderers
    /// that do not map resources keep the default implementation.
    func renderHTML(from source: String, baseURL: URL?) async throws -> String
}

extension PreviewRenderer {
    func renderHTML(from source: String, baseURL: URL?) async throws -> String {
        try await renderHTML(from: source)
    }
}
