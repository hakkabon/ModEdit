import Foundation
import Testing
@testable import ModEditCore
@testable import ModEditAppKit

struct DocumentStorageTests {
    @Test func retainedSnapshotsAndWindowReadsSurviveEditsAndReloads() {
        let document = EditorDocument()
        document.setText("one\r\n😀two\n")
        let saved = document.snapshot()
        #expect(document.textSnapshot(upTo: 3) == nil)
        #expect(document.text(in: NSRange(location: 5, length: 2)) == "😀")
        document.replaceText(in: NSRange(location: 3, length: 2), with: "\nnext\n")
        #expect(document.text == "one\nnext\n😀two\n")
        #expect(document.content.text == document.snapshot().text)
        #expect(document.textSnapshot(upTo: document.textLength) == document.text)
        #expect(saved.text == "one\r\n😀two\n")
        #expect(saved.generation < document.snapshot().generation)
        document.recordSuccessfulWrite(generation: saved.generation)
        #expect(document.isDirty)
        document.setText("replacement")
        #expect(document.snapshot().text == "replacement")
        #expect(saved.text == "one\r\n😀two\n")
    }

    @Test func documentQueriesMatchRebuiltIndexAfterEdits() {
        let document = EditorDocument()
        var source = String(repeating: "a\r\nb\nc\r", count: 1000)
        document.setText(source)
        // Deliberately edit across CRLF and rope chunk boundaries. The document
        // API must agree with the flat reference used by the existing gutter.
        for offset in [4095, 4096, 4097, 0, 7000, 17] {
            let range = NSRange(location: offset, length: 2)
            source = (source as NSString).replacingCharacters(in: range, with: "\r\nnew\n")
            document.replaceText(in: range, with: "\r\nnew\n")
            let reference = LineIndex(text: source)
            #expect(document.text == source)
            #expect(document.numberOfLines == reference.lineCount)
            for location in stride(from: 0, through: document.textLength, by: 19) {
                let actual = document.lineAndColumn(at: location)
                let expected = reference.lineAndColumn(at: location)
                #expect(actual.line == expected.line && actual.column == expected.column)
                #expect(document.isLineStart(at: location) == reference.isLineStart(at: location))
            }
            for line in 1...reference.lineCount {
                #expect(document.lineStart(atLine: line) == reference.starts[line - 1])
            }
        }
        #expect(document.lineStart(atLine: Int.min) == 0)
        #expect(document.lineStart(atLine: Int.max) == LineIndex(text: source).starts.last)
    }
}
