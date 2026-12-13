import IncrementalParsing
import LanguageTooling
import ModEditCore
import PascalLanguage
import UniformTypeIdentifiers

private let pascalTypeIdentifier = "io.github.hakkabon.pascal-source"
private let pascalDescriptor = PascalProvider().descriptor

extension UTType {
    static let pascalSource = UTType(importedAs: pascalTypeIdentifier, conformingTo: .plainText)
}

/// Host presentation only. Grammar, tokens, recovery and binding policy stay
/// in Pascal-LanguageKit; adding this adapter must not introduce another lexer.
struct PascalFormat: DocumentFormat {
    let id = pascalDescriptor.id
    let displayName = pascalDescriptor.displayName
    let contentTypes: [UTType] = [.pascalSource]
    var contentTypeIdentifiers: [String] { [pascalTypeIdentifier] + contentTypes.map(\.identifier) }
    let fileExtensions = pascalDescriptor.fileExtensions
    let usesProviderHighlighting = true
    let supportsPreview = false
    var highlightRules: [HighlightRule] { [] }
    func makePreviewRenderer() -> (any PreviewRenderer)? { nil }
}

struct PascalEditorLanguageProvider: EditorLanguageProvider {
    let supportsSyntaxInspection = true
    let supportsCompletion = true
    let supportsDefinition = true
    private let provider = PascalProvider()
    let documentFormat: any DocumentFormat = PascalFormat()
    var descriptor: LanguageProviderDescriptor { provider.descriptor }
    func makeToolingSession() -> any LanguageToolingSession { provider.makeToolingSession() }
    // Real document URIs are needed for navigation; a kit's default URI is
    // appropriate for standalone examples, not a file opened in the editor.
    func makeToolingSession(documentURI: String) -> any LanguageToolingSession {
        provider.makeToolingSession(documentURI: documentURI)
    }
}
