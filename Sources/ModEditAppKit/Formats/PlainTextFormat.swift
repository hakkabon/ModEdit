import ModEditCore
import UniformTypeIdentifiers

struct PlainTextFormat: DocumentFormat {
    let id = "plaintext"
    let displayName = "Plain Text"
    let contentTypes: [UTType] = [.plainText, .utf8PlainText]
    let fileExtensions = ["txt", "text", "log"]

    var highlightRules: [HighlightRule] { [] }
    func makePreviewRenderer() -> (any PreviewRenderer)? { nil }
}

/// Raw JavaScript islands have source coordinates even without a JavaScript kit.
struct ScriptIslandFormat: DocumentFormat {
    let id = "javascript"
    let displayName = "JavaScript"
    let contentTypes: [UTType] = []
    let fileExtensions: [String] = []
    let highlightRules: [HighlightRule] = []
    func makePreviewRenderer() -> (any PreviewRenderer)? { nil }
}
