import Foundation
import IncrementalParsing
import Testing
@testable import ModEditCore
@testable import ModEditAppKit

@Suite struct IslandGrammarTests {
    @Test func htmlRawTextAndAttributesRespectHostBoundaries() {
        let source = """
        <!-- <style>fake</style> --><textarea><style>skip</style></textarea>
        <STYLE title=">">a{}</style><script data-type="application/json">"<style>"</script>
        <script type=application/ld+json>{"key":1}</script>
        """
        let regions = HTMLEmbeddedRegionResolver().regions(in: .init(text: source, revision: .init(1)))
        #expect(regions.map(\.languageID) == ["css","javascript","json"])
        #expect(regions.map { (source as NSString).substring(with: NSRange(location: $0.range.location, length: $0.range.length)) }
            == ["a{}", #""<style>""#, #"{"key":1}"#])
    }

    @Test func markdownUsesHostNodesForMathAndFences() {
        let source = "😀 $x$ and `$code$` and \\$escaped\n\n~~~~text\n```json\n{}\n```\n~~~~\n\n~~~pl0\nbegin end.\n~~~"
        let regions = MarkdownEmbeddedRegionResolver().regions(in: .init(text: source, revision: .init(1)))
        #expect(regions.map(\.languageID) == ["latex","pl0"])
        #expect(regions.map { (source as NSString).substring(with: NSRange(location: $0.range.location, length: $0.range.length)) }
            == ["x","begin end.\n"])
    }

    @Test func insertingSiblingRetainsSessionAndRelocatesCachedDiagnostics() async throws {
        let provider = try #require(FormatRegistry.standard.provider(withID: "markdown"))
        let session = provider.makeSession()
        let bad = "```json\n{\"x\":1,}\n```"
        let first = try await session.analyze(.init(text: bad, revision: .init(1)))
        let prefix = "```json\n{}\n```\n\n"
        let next = try await session.analyze(.init(text: prefix + bad, revision: .init(2)))
        #expect(next.embeddedRegions.last?.id == first.embeddedRegions.first?.id)
        let diagnostic = try #require(first.diagnostics.first)
        #expect(next.diagnostics.first?.id == diagnostic.id)
        #expect(next.diagnostics.first?.range.location == diagnostic.range.location + prefix.utf16.count)
        #expect(next.evidence(for: "embedded.markdown.json.0.lexing") == nil)
        let fixed = try await session.analyze(.init(text: prefix + bad.replacingOccurrences(of: ",}", with: "}"), revision: .init(3)))
        #expect(fixed.diagnostics.isEmpty)
        #expect(fixed.evidence(for: "embedded.markdown.json.0.lexing")?.strategy == .incremental)
    }
}
