import Foundation
import Testing
@testable import ModEditCore
@testable import ModEditAppKit

struct UTF16TextBufferTests {
    @Test func chunkBoundariesPreserveSurrogatesAndCRLF() {
        for source in [String(repeating: "a", count: 4095) + "\r\n" + String(repeating: "b", count: 4095),
                       String(repeating: "a", count: 4095) + "😀" + String(repeating: "b", count: 4095)] {
            let buffer = UTF16TextBuffer(source)
            #expect(buffer.string() == source)
            #expect(buffer.validateInvariants())
            let lines = LineIndex(text: source)
            #expect(buffer.lineCount == lines.lineCount)
            for offset in [0, 4095, 4096, 4097, source.utf16.count] {
                let actual = buffer.lineAndColumn(at: offset)
                let expected = lines.lineAndColumn(at: offset)
                #expect(actual.line == expected.line && actual.column == expected.column)
                #expect(buffer.isLineStart(at: offset) == lines.isLineStart(at: offset))
            }
        }
    }
    @Test func randomEditsMatchFlatUTF16AndLineIndex() {
        var expected = Array(String(repeating: "a\r\n😀b\nc\r", count: 1500).utf16)
        var buffer = UTF16TextBuffer(String(decoding: expected, as: UTF16.self))
        var seed: UInt64 = 0x524F5045
        func next(_ limit: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1
            return Int((seed >> 16) % UInt64(limit))
        }
        let replacements = ["", "x", "\r", "\n", "\r\n", "😀", "潮\r\nz"]
        for step in 0..<700 {
            let start = next(expected.count + 1)
            let length = next(min(32, expected.count - start) + 1)
            let replacement = replacements[next(replacements.count)]
            expected.replaceSubrange(start..<(start + length), with: replacement.utf16)
            buffer.replace(in: NSRange(location: start, length: length), with: replacement)
            let text = String(decoding: expected, as: UTF16.self)
            #expect(buffer.string() == text, "edit \(step)")
            #expect(buffer.length == expected.count)
            #expect(buffer.validateInvariants(), "edit \(step)")
            let lines = LineIndex(text: text)
            #expect(buffer.lineCount == lines.lineCount, "edit \(step)")
            for _ in 0..<8 {
                let offset = next(expected.count + 1)
                let actual = buffer.lineAndColumn(at: offset)
                let wanted = lines.lineAndColumn(at: offset)
                #expect(actual.line == wanted.line && actual.column == wanted.column, "edit \(step), offset \(offset)")
                #expect(buffer.isLineStart(at: offset) == lines.isLineStart(at: offset))
                let line = next(lines.lineCount) + 1
                #expect(buffer.lineStart(atLine: line) == lines.starts[line - 1])
                let end = min(offset + 31, expected.count)
                #expect(buffer.string(in: NSRange(location: offset, length: end - offset)) == String(decoding: expected[offset..<end], as: UTF16.self))
            }
        }
    }
    @Test func repeatedFrontEditsRemainBalancedAndDeletionReleasesContent() {
        var buffer = UTF16TextBuffer(String(repeating: "body\r\n", count: 4000))
        for step in 0..<3000 {
            buffer.replace(in: NSRange(location: 0, length: 0), with: step % 2 == 0 ? "x" : "\n")
            if step % 100 == 0 { #expect(buffer.validateInvariants()) }
        }
        #expect(buffer.validateInvariants())
        buffer.replace(in: NSRange(location: 0, length: buffer.length), with: "")
        #expect(buffer.length == 0 && buffer.lineCount == 1 && buffer.string().isEmpty)
        #expect(buffer.lineStart(atLine: 500) == 0)
        #expect(buffer.lineAndColumn(at: 200).line == 1)
        #expect(buffer.validateInvariants())
    }
}

extension UTF16TextBufferTests {
    @Test func asciiSnapshotsAndSlicesAfterUnicodeEdits() {
        let source = String(repeating: "ASCII\0\r\n", count: 2000)
        var buffer = UTF16TextBuffer(source)
        let range = NSRange(location: 4093, length: 4102)
        #expect(buffer.string(in: range) == (source as NSString).substring(with: range))
        buffer.replace(in: NSRange(location: 4096, length: 0), with: "😀")
        #expect(buffer.string() == (source as NSString).replacingCharacters(
            in: NSRange(location: 4096, length: 0), with: "😀"))
        buffer.replace(in: NSRange(location: 4096, length: 2), with: "")
        #expect(buffer.string() == source)
        #expect(buffer.validateInvariants())
    }
}
