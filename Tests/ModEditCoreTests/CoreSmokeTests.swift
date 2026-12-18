import Foundation
import IncrementalParsing
import Testing
import ModEditCore

struct CoreSmokeTests {
    @Test func sharedStoragePreservesUnicodeAndLineEndings() {
        var text = UTF16TextBuffer("😀\r\nsecond\n")
        text.replace(in: NSRange(location: 4, length: 6), with: "third")
        #expect(text.string() == "😀\r\nthird\n")
        #expect(text.lineCount == 3)
        #expect(text.validateInvariants())
    }
    @Test func sharedFileEncodingRoundTrips() throws {
        let bytes = try TextIO.encode("Café 😀\r\n", as: .utf16LittleEndian, byteOrderMark: .utf16LittleEndian)
        let read = try TextIO.decode(bytes)
        #expect(read.text == "Café 😀\r\n")
        #expect(try TextIO.encode(read.text, as: read.encoding, byteOrderMark: read.byteOrderMark) == bytes)
    }
    @Test func sharedPreviewEscapesSourceAndTypesetsMath() async throws {
        let session = MarkdownAuthoringSession()
        let result = try await session.update(.init(text: "**shared** and $x^2$", revision: .init(1)))
        let html = try #require(result.previewHTML)
        #expect(html.contains("<strong>shared</strong>"))
        #expect(html.contains("<msup>"))
    }
}

extension CoreSmokeTests {
    @Test func coalescedTransitionsRespectUnicodeAndCRLFAndRevisionHops() throws {
        for (old, new) in [("😀\r\nx", "😃\nx"), ("*é*", "*e\u{0301}*"), ("one\r\ntwo", "one\ntwo") ] {
            let previous = IncrementalParsing.SourceSnapshot(text: old, revision: .init(1))
            let current = IncrementalParsing.SourceSnapshot(text: new, revision: .init(8))
            let change = try #require(try EditorSourceTransition.change(from: previous, to: current))
            #expect(change.after.revision == current.revision)
            #expect(change.after.text.utf8.elementsEqual(new.utf8))
        }
    }
}

extension CoreSmokeTests {
    @Test func sharedDocumentPreservesSaveGenerationAndRetainedSnapshots() throws {
        let document = EditorTextDocument(registry: ["plain"], format: "plain")
        let decoded = try TextIO.decode(Data("one\r\ntwo".utf8))
        document.load(decoded, format: "plain")
        let saved = document.snapshot()
        _ = document.replaceText(in: NSRange(location: 5, length: 3), with: "three")
        document.recordSuccessfulWrite(generation: saved.generation)
        #expect(document.isDirty)
        #expect(saved.text == "one\r\ntwo")
        #expect(document.text == "one\r\nthree")
        #expect(document.numberOfLines == 2)
        document.recordSuccessfulWrite(generation: document.snapshot().generation)
        #expect(!document.isDirty)
    }
}
