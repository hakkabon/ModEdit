#if MODEDIT_STAGED_MARKDOWN
import Foundation
import Testing
import IncrementalParsing
@testable import ModEditCore
@testable import ModEditAppKit

struct FrontMatterIntegrationTests {
    @Test func metadataUsesTheEmbeddedProviderAndStaysOutOfPreview() async throws {
        let source = "---\ntitle: Hidden metadata\ntags: [one\nnext: valid\n---\n\n# Visible body\n"
        let provider = try #require(FormatRegistry.standard.provider(withID: "markdown"))
        let result = try await provider.makeSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.embeddedRegions.map(\.languageID) == ["yaml-metadata"])
        #expect(result.tokens.contains { $0.modifiers.contains("embedded.yaml-metadata") })
        #expect(result.recoveryEdits.contains {
            if case .insert(let text, _) = $0.action { return text == "]" }; return false
        })
        let html = try await MarkdownPreviewRenderer().renderHTML(from: source, baseURL: nil)
        #expect(!html.contains("Hidden metadata"))
        #expect(html.contains("Visible body"))
    }
}

#endif
