import ModEditCore
import OrgLanguage
import IncrementalParsing
import LanguageTooling
import UniformTypeIdentifiers

private let orgTypeIdentifier = "io.github.hakkabon.org-source"

extension UTType {
    static let orgSource = UTType(importedAs: orgTypeIdentifier, conformingTo: .plainText)
}

/// All lexical rules and syntax projection live in the language kit.
struct OrgFormat: DocumentFormat {
    let id = "org"
    let displayName = "Org"
    let contentTypes: [UTType] = [.orgSource]
    var contentTypeIdentifiers: [String] { [orgTypeIdentifier] + contentTypes.map(\.identifier) }
    let fileExtensions = ["org"]
    let usesProviderHighlighting = true
    // Capability queries must not construct a parser/preview session.
    let supportsPreview = true
    let supportsPreviewSourceMapping = true
    var highlightRules: [HighlightRule] { [] }
    func makePreviewRenderer() -> (any PreviewRenderer)? { OrgPreviewRenderer() }
}

struct OrgEditorLanguageProvider: EditorLanguageProvider {
    private let provider = OrgProvider()
    let documentFormat: any DocumentFormat = OrgFormat()
    var descriptor: LanguageProviderDescriptor { provider.descriptor }
    func makeToolingSession() -> any LanguageToolingSession { provider.makeToolingSession() }
}

/// The preview keeps an independent native session; grammar ownership and
/// recovery policy remain identical to the source editor's language service.
struct OrgPreviewRenderer: PreviewRenderer {
    private let session = OrgSession()
    func renderHTML(from source: String) async throws -> String {
        PreviewPage.wrap(body: try await session.html(for: source))
    }
}
