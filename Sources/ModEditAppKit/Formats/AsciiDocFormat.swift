import ModEditCore
import AsciiDocLanguage
import IncrementalParsing
import LanguageTooling
import UniformTypeIdentifiers

private let asciiDocTypeIdentifier = "io.github.hakkabon.asciidoc"

extension UTType {
    static let asciiDocSource = UTType(importedAs: asciiDocTypeIdentifier, conformingTo: .plainText)
}

/// All lexical rules and syntax projection live in the language kit.
struct AsciiDocFormat: DocumentFormat {
    let id = "asciidoc"
    let displayName = "AsciiDoc"
    let contentTypes: [UTType] = [.asciiDocSource]
    var contentTypeIdentifiers: [String] { [asciiDocTypeIdentifier] + contentTypes.map(\.identifier) }
    let fileExtensions = ["adoc", "asciidoc", "asc"]
    let usesProviderHighlighting = true
    // Capability queries must not construct a parser/preview session.
    let supportsPreview = true
    let supportsPreviewSourceMapping = true
    var highlightRules: [HighlightRule] { [] }
    func makePreviewRenderer() -> (any PreviewRenderer)? { AsciiDocPreviewRenderer() }
}

struct AsciiDocEditorLanguageProvider: EditorLanguageProvider {
    private let provider = AsciiDocProvider()
    let documentFormat: any DocumentFormat = AsciiDocFormat()
    var descriptor: LanguageProviderDescriptor { provider.descriptor }
    func makeToolingSession() -> any LanguageToolingSession { provider.makeToolingSession() }
}

/// The preview keeps an independent native session; grammar ownership and
/// recovery policy remain identical to the source editor's language service.
struct AsciiDocPreviewRenderer: PreviewRenderer {
    private let session = AsciiDocSession()
    func renderHTML(from source: String) async throws -> String {
        PreviewPage.wrap(body: try await session.html(for: source))
    }
}
