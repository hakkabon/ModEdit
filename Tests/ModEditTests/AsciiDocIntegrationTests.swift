import Foundation
import Testing
import IncrementalParsing
@testable import ModEditCore
@testable import ModEditAppKit

struct AsciiDocIntegrationTests {
    @Test func sourceProviderAndPreviewShareGrammarAndRecovery() async throws {
        #expect(FormatRegistry.standard.format(for: .asciiDocSource).id == "asciidoc")
        #expect(AsciiDocFormat().fileExtensions.contains("adoc"))
        #expect(!AsciiDocFormat().supportsRenderedEditing)
        let provider = try #require(FormatRegistry.standard.provider(withID: "asciidoc"))
        let source = "= Title 😀\n\nA *broken\n"
        let result = try await provider.makeSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.tokens.contains { $0.classification == "heading" })
        #expect(result.recoveryEdits.contains {
            if case .insert(let spelling, _) = $0.action { return spelling == "*" }; return false
        })
        let html = try await AsciiDocPreviewRenderer().renderHTML(from: source)
        #expect(html.contains("<h1"))
        #expect(html.contains("<strong>broken</strong>"))
        #expect(html.contains("data-source-line="))
    }
}

extension AsciiDocIntegrationTests {
    @MainActor @Test func openingByDeclaredIdentifierOrExtensionNeedsNoSystemRegistration() throws {
        let document = ModEditDocument()
        try document.read(from: Data("= Title\n".utf8), ofType: "io.github.hakkabon.asciidoc")
        #expect(document.buffer.currentFormat.id == "asciidoc", "UTI: \(AsciiDocFormat().contentTypes.map(\.identifier)); URL: \(String(describing: document.fileURL))")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ADOC")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("= Title\n".utf8).write(to: url)
        try document.read(from: url, ofType: "public.plain-text")
        #expect(document.buffer.currentFormat.id == "asciidoc")
    }
}
