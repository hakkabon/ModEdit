import Foundation
import Testing
@testable import ModEditCore

struct DiagnosticSourceExcerptTests {
    @Test func utf16RangeKeepsEmojiAndCombiningCharactersIntact() throws {
        let source = "{😀} cafe\u{301}.Missing := 1"
        let range = (source as NSString).range(of: "Missing")
        let excerpt = make(source, range)
        let line = try #require(excerpt.lines.first)
        #expect(excerpt.column == range.location + 1)
        #expect(line.prefix == "{😀} cafe\u{301}.")
        #expect(line.marked == "Missing")
        #expect(line.suffix == " := 1")
        #expect(!line.insertion)
    }

    @Test func tabsExpandAcrossTheMarkedRange() throws {
        let excerpt = make("\tfoo\tbar", NSRange(location: 1, length: 4))
        let line = try #require(excerpt.lines.first)
        #expect(line.prefix == "    ")
        #expect(line.marked == "foo ")
        #expect(line.suffix == "bar")
    }

    @Test func insertionBeforeExistingTextDoesNotUnderlineThatText() throws {
        let line = try #require(make("😀begin end", NSRange(location: 7, length: 0)).lines.first)
        #expect(line.prefix == "😀begin")
        #expect(line.marked.isEmpty)
        #expect(line.suffix == " end")
        #expect(line.insertion)
    }

    @Test(arguments: ["", "end", "end\n", "end\r\n", "end\r"])
    func missingTokenAtEOFHasAVisibleInsertionPosition(source: String) throws {
        let excerpt = make(source, NSRange(location: source.utf16.count, length: 0))
        let line = try #require(excerpt.lines.last)
        #expect(line.insertion)
        #expect(line.marked.isEmpty)
        #expect(line.prefix == (source == "end" ? "end" : ""))
        #expect(excerpt.line == (source.isEmpty || source == "end" ? 1 : 2))
    }

    @Test func multilineRangesExcludeAnUnmarkedFollowingLine() {
        let excerpt = make("one\r\ntwo\r\nthree", NSRange(location: 1, length: 9))
        #expect(excerpt.lines.map(\.number) == [1, 2])
        #expect(excerpt.lines.map(\.marked) == ["ne", "two"])
        #expect(excerpt.lines.allSatisfy { !$0.marked.contains("\r") && !$0.marked.contains("\n") })
    }

    @Test func longMultilineRangesShowBothEndsWithBoundedContext() {
        let excerpt = make("a\nb\nc\nd\ne\nf", NSRange(location: 0, length: 11))
        #expect(excerpt.lines.map(\.number) == [1, 2, 6])
        #expect(excerpt.lines.map(\.marked) == ["a", "b", "f"])
    }

    @Test func hugeLinesAreClippedAroundTheProblem() throws {
        let source = String(repeating: "x", count: 100_000) + "😀Missing" + String(repeating: "y", count: 100_000)
        let excerpt = make(source, (source as NSString).range(of: "Missing"))
        let line = try #require(excerpt.lines.first)
        #expect(line.prefix.hasPrefix("…"))
        #expect(line.prefix.hasSuffix("😀"))
        #expect(line.marked == "Missing")
        #expect(line.suffix.hasSuffix("…"))
        #expect((line.prefix + line.marked + line.suffix).utf16.count < 280)
    }

    @Test func outOfBoundsRangesClampToTheCurrentSource() throws {
        let line = try #require(make("end", NSRange(location: Int.max, length: Int.max)).lines.first)
        #expect(line.prefix == "end")
        #expect(line.insertion)
    }

    private func make(_ source: String, _ range: NSRange) -> DiagnosticSourceExcerpt {
        DiagnosticSourceExcerpt(buffer: UTF16TextBuffer(source), range: range, tabWidth: 4)
    }
}
