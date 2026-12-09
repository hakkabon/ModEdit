import ModEditCore
import UniformTypeIdentifiers

extension UTType {
    static let bibTeXSource = UTType(importedAs: "org.tug.bibtex", conformingTo: .plainText)
}

/// Bibliography source editing uses the same Problems and repair UI as code.
struct BibTeXFormat: DocumentFormat {
    let id = "bibtex"
    let displayName = "BibTeX"
    let contentTypes: [UTType] = [.bibTeXSource]
    let fileExtensions = ["bib"]
    let usesProviderHighlighting = true
    var highlightRules: [HighlightRule] { [] }
    func makePreviewRenderer() -> (any PreviewRenderer)? { nil }
}
