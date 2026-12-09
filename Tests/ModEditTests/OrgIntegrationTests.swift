import Foundation
import Testing
import IncrementalParsing
@testable import ModEditCore
@testable import ModEditAppKit

struct OrgIntegrationTests {
    @Test func grammarOwnedSourceAndPreviewShareRecovery() async throws {
        let provider = try #require(FormatRegistry.standard.provider(withID: "org"))
        let source = "* TODO Title 😀\n\nA *broken\n"
        let result = try await provider.makeSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.tokens.contains { $0.classification == "heading" })
        #expect(result.recoveryEdits.contains {
            if case .insert(let spelling, _) = $0.action { return spelling == "*" }; return false
        })
        let html = try await OrgPreviewRenderer().renderHTML(from: source)
        #expect(html.contains("org-todo"))
        #expect(html.contains("<strong>broken</strong>"))
        #expect(html.contains("data-source-line="))
        #expect(OrgFormat().supportsPreview && !OrgFormat().supportsRenderedEditing)
    }
    @MainActor @Test func openingByDeclaredIdentifierAndExtensionWorksBeforeSystemRegistration() throws {
        let document = ModEditDocument()
        try document.read(from: Data("* Title\n".utf8), ofType: "io.github.hakkabon.org-source")
        #expect(document.buffer.currentFormat.id == "org", "UTI: \(OrgFormat().contentTypes.map(\.identifier)); URL: \(String(describing: document.fileURL))")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ORG")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("* Title\n".utf8).write(to: url)
        try document.read(from: url, ofType: "public.plain-text")
        #expect(document.buffer.currentFormat.id == "org")
    }
    @Test func onlyValidatedLiteralKeywordsBecomeGhostHints() {
        let edit = LanguageProviderRecoveryEdit(action: .insert(terminal: "#+end_src\r\n", atUTF16Offset: 4), diagnosticID: "close")
        let analysis = LanguageProviderAnalysis(languageID: "org", revision: .init(1), recoveryEdits: [edit])
        #expect(PL0EditorVisualization(analysis: analysis).insertions.isEmpty)
        #expect(PL0EditorVisualization(analysis: analysis, insertionReplacements: [edit: "#+end_src\r\n"]).insertions.first?.spelling == "#+end_src↵")
        #expect(PL0EditorVisualization.Insertion("identifier", at: 0) == nil)
    }
}
