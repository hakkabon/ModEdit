import Foundation
import IncrementalParsing
import ModEditCore
import Testing

struct MarkdownAuthoringTests {
    @Test func metadataRepairsAndPreviewUseTheSameSourceRevision() async throws {
        let session = MarkdownAuthoringSession()
        let source = "---\r\ntitle: Café 😀\r\ntags: [one\r\n---\r\n\r\n# Visible body\r\n"
        let initial = try await session.update(.init(text: source, revision: .init(1)))
        #expect(initial.previewHTML?.contains("Visible body") == true)
        #expect(initial.previewHTML?.contains("Café") == false)
        let fix = try #require(initial.analysis.recoveryEdits.first { MarkdownAuthoringSession.replacement(for: $0) == "]" })
        let repaired = (source as NSString).replacingCharacters(in: NSRange(location: fix.range.location, length: fix.range.length), with: "]")
        let next = try await session.update(.init(text: repaired, revision: .init(7)))
        #expect(next.analysis.diagnostics.isEmpty)
        #expect(next.snapshot.text == repaired)
        let fresh = try await MarkdownAuthoringSession().update(.init(text: repaired, revision: .init(7)))
        #expect(next.previewHTML == fresh.previewHTML)
        #expect(next.tokens == fresh.tokens)
    }

    @Test func localEditRetainsUnchangedBlocksAndMatchesFreshProjection() async throws {
        let source = "# Title\n\n" + (0..<80).map { "Paragraph \($0) stays here.\n\n" }.joined()
        let session = MarkdownAuthoringSession()
        _ = try await session.update(.init(text: source, revision: .init(1)))
        let edited = source.replacingOccurrences(of: "Paragraph 40", with: "Paragraph 😀 40")
        let next = try await session.update(.init(text: edited, revision: .init(3)))
        let fresh = try await MarkdownAuthoringSession().update(.init(text: edited, revision: .init(3)))
        #expect(next.previewHTML == fresh.previewHTML)
        #expect(next.tokens == fresh.tokens)
        #expect(next.reusedBlocks > 0)
        #expect(next.parsedUTF16Units < edited.utf16.count)
    }

    @Test func sameSourceAdvancesRevisionWithoutReportingAnotherParse() async throws {
        let session = MarkdownAuthoringSession()
        _ = try await session.update(.init(text: "# Same", revision: .init(1)))
        let next = try await session.update(.init(text: "# Same", revision: .init(9)))
        #expect(next.parsedUTF16Units == 0)
        #expect(next.reusedBlocks > 0)
        #expect(next.analysis.revision.rawValue == 9)
    }

    @Test func rejectedRevisionDoesNotLoseTheAcceptedDocument() async throws {
        let session = MarkdownAuthoringSession()
        _ = try await session.update(.init(text: "# One", revision: .init(2)))
        await #expect(throws: (any Error).self) {
            try await session.update(.init(text: "# Stale", revision: .init(1)))
        }
        let next = try await session.update(.init(text: "# Two", revision: .init(5)))
        #expect(next.previewHTML?.contains("Two") == true)
        #expect(next.previewHTML?.contains("Stale") == false)
    }
}

extension MarkdownAuthoringTests {
    @Test func canonicalUnicodeChangesStillReparseTheirDifferentUTF16Ranges() async throws {
        let session = MarkdownAuthoringSession()
        _ = try await session.update(.init(text: "# Caf\u{e9}", revision: .init(1)))
        let source = "# Cafe\u{301}"
        let result = try await session.update(.init(text: source, revision: .init(2)))
        let fresh = try await MarkdownAuthoringSession().update(.init(text: source, revision: .init(2)))
        #expect(result.parsedUTF16Units > 0)
        #expect(result.tokens == fresh.tokens)
        #expect(result.snapshot.text.utf8.elementsEqual(source.utf8))
    }

    @Test func externalReloadRejectsRangesFromThePreviousNativeGeneration() throws {
        let document = EditorTextDocument(registry: ["markdown"], format: "markdown")
        document.setText("a long paragraph")
        let previous = document.snapshot()
        document.load(try TextIO.decode(Data("x".utf8)), format: "markdown")
        #expect(document.replaceText(in: NSRange(location: 10, length: 4), with: "new",
                                     ifGeneration: previous.generation) == nil)
        #expect(document.text == "x")
        let current = document.snapshot()
        #expect(document.replaceText(in: NSRange(location: 1, length: 0), with: "y",
                                     ifGeneration: current.generation) != nil)
        #expect(document.text == "xy")
    }
}
