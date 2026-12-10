import Foundation
import RenderedText
import Testing
@testable import ModEditCore

struct ProjectionRangeQueryTests {
    /// The full projection is the oracle for localized range queries, including
    /// partially intersecting runs and the raw caret line. Edits change both
    /// block boundaries and the lengths of Unicode source/display spellings.
    @Test(arguments: [false, true])
    func localizedQueriesMatchFullProjectionAfterEdits(latex: Bool) throws {
        let seed = latex
            ? "\\section{Café}\n\\textbf{A 👩🏽‍💻 word} and \\alpha.\n\n\\emph{Tail}\n"
            : "# Café\n\nA 👩🏽‍💻 **word**, &amp; [link](https://example.com).\n\n![alt](a.png)\n"
        var presentation = try RenderedEditorPresentation(source: String(repeating: seed, count: 5), latex: latex)
        var random: UInt64 = 0xA11CE
        func next(_ limit: Int) -> Int {
            random = random &* 6364136223846793005 &+ 1442695040888963407
            return Int((random >> 32) % UInt64(max(1, limit)))
        }
        for step in 0..<25 {
            let source = presentation.source as NSString
            let start = next(source.length + 1)
            // Keep edits on scalar boundaries while queries below deliberately
            // include individual UTF-16 units inside surrogate pairs.
            let character = start < source.length ? source.rangeOfComposedCharacterSequence(at: start)
                : NSRange(location: source.length, length: 0)
            let edit = SourceEdit(range: character.location..<(character.location + (step % 3 == 0 ? character.length : 0)),
                                  replacement: ["x", "é", "e\u{301}", "😀", "\n", "*", "{", "}"][next(8)])
            try presentation.apply(edit)
            let fresh = try RenderedEditorPresentation(source: presentation.source, latex: latex)
            #expect(presentation.substitutions == fresh.substitutions)
            #expect(presentation.images == fresh.images)
            let active = presentation.lineRange(containing: next(presentation.sourceLength + 1))
            for caret in [nil, active] as [Range<Int>?] {
                let full = fresh.spans(activeLine: caret)
                var queries = [-10 ..< -1, 0..<1, presentation.sourceLength..<(presentation.sourceLength + 10),
                               (presentation.sourceLength + 1)..<(presentation.sourceLength + 20)]
                for _ in 0..<40 {
                    let lower = next(presentation.sourceLength + 10) - 5
                    queries.append(lower..<(lower + next(90)))
                }
                for query in queries {
                    let lower = max(0, query.lowerBound)
                    let upper = min(presentation.sourceLength, query.upperBound)
                    let expected = lower < upper ? full.filter { $0.sourceRange.overlaps(lower..<upper) } : []
                    #expect(presentation.spans(intersecting: query, activeLine: caret) == expected)
                }
            }
        }
    }

    @Test func unchangedUnicodeIsNotASubstitution() throws {
        let prose = "Café e\u{301} 👩🏽‍💻 漢字\n"
        let markdown = try RenderedEditorPresentation(source: prose + "\n&amp;\n")
        #expect(markdown.substitutions.map(\.displayText) == ["&"])
        let latex = try RenderedEditorPresentation(source: prose + "\\alpha\n", latex: true)
        #expect(latex.substitutions.map(\.displayText) == ["α"])
    }
}
