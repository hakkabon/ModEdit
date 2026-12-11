import Foundation
import RenderedText
import Testing
@testable import ModEditCore

struct ProjectionPrefixReuseTests {
    @Test(arguments: [false, true])
    func tailEditsMatchFreshProjectionsAndKeepEarlierSnapshots(latex: Bool) throws {
        let unit = latex
            ? "\\section{Café} e\u{301} 👩🏽‍💻\n\\textbf{A {bold} word} and \\alpha.\n\n"
            : "# Café e\u{301} 👩🏽‍💻\n\nA **bold** word &amp; [link](x).\n\n![solo](a.png)\n\n"
        let source = String(repeating: unit, count: 6) + "TAIL\n"
        var presentation = try RenderedEditorPresentation(source: source, latex: latex)
        let snapshot = presentation
        for replacement in ["TAIL é", "TAIL\nnew", "TAIL 😀", "TAIL"] {
            let tail = (presentation.source as NSString).range(of: "TAIL")
            try apply(.init(range: tail.location..<presentation.sourceLength,
                            replacement: replacement + "\n"), to: &presentation, latex: latex)
            #expect(presentation.text.reusableSourcePrefixEnd > 0)
            #expect(snapshot.source == source)
            #expect(snapshot.text.document == (try RenderedEditorPresentation(source: source, latex: latex)).text.document)
        }
        // Clearing the document must discard the retained prefix and metadata.
        try apply(.init(range: 0..<presentation.sourceLength, replacement: ""),
                  to: &presentation, latex: latex)
        #expect(presentation.substitutions.isEmpty)
        #expect(presentation.images.isEmpty)
    }

    @Test func latexRecoveryAndMultilineFormattingRespectParserRestarts() throws {
        let source = "\\section{Keep}\n\\textbf{unfinished\n\\section{Tail}\nlast\n"
        var presentation = try RenderedEditorPresentation(source: source, latex: true)
        let opener = (source as NSString).range(of: "\\textbf").location
        // A closer typed much later can change styling back at the opener.
        // The projection must follow the parser's rollback, not the edit line.
        try apply(.init(range: presentation.sourceLength..<presentation.sourceLength,
                        replacement: "}\n"), to: &presentation, latex: true)
        #expect(presentation.text.reusableSourcePrefixEnd <= opener)
        try replace("Keep", with: "\\emph{New}", in: &presentation, latex: true)
        try replace("\\textbf{", with: "\\begin{verbatim}\n", in: &presentation, latex: true)
        try replace("last", with: "last\n\\end{verbatim}", in: &presentation, latex: true)
    }

    @Test func markdownReferenceChangesCanInvalidateEarlierBlocks() throws {
        var presentation = try RenderedEditorPresentation(source:
            "# Title\n\nA [link][ref] and &amp;.\n\n![solo](a.png)\n\n[ref]: old.html\n")
        try replace("old.html", with: "new.html", in: &presentation, latex: false)
        #expect(presentation.spans(activeLine: nil).contains { $0.attributes.linkDestination == "new.html" })
        try replace("[ref]: new.html", with: "", in: &presentation, latex: false)
        try replace("# Title", with: "~~~\n# Title", in: &presentation, latex: false)
    }

    @Test func imageMetadataUsesTheCompleteChangedLine() throws {
        var presentation = try RenderedEditorPresentation(source:
            "Prefix &amp;.\n\n![solo](a.png)\n\nTAIL\n")
        #expect(presentation.images.first?.isStandalone == true)
        try replace("\n\nTAIL", with: "TAIL", in: &presentation, latex: false)
        #expect(presentation.images.first?.isStandalone == false)
        try replace("TAIL", with: "\n\nTAIL", in: &presentation, latex: false)
        #expect(presentation.images.first?.isStandalone == true)
        try replace("a.png", with: "nested(b).png", in: &presentation, latex: false)
        try replace("![solo]", with: "![other &amp;]", in: &presentation, latex: false)
    }

    private func replace(_ needle: String, with replacement: String,
                         in presentation: inout RenderedEditorPresentation, latex: Bool) throws {
        let range = (presentation.source as NSString).range(of: needle)
        try #require(range.location != NSNotFound)
        try apply(.init(range: range.location..<NSMaxRange(range), replacement: replacement),
                  to: &presentation, latex: latex)
    }

    /// Fresh construction remains the independent oracle for runs, mapping,
    /// headings, image context and host-visible styling after every edit.
    private func apply(_ edit: SourceEdit, to presentation: inout RenderedEditorPresentation,
                       latex: Bool) throws {
        try presentation.apply(edit)
        let fresh = try RenderedEditorPresentation(source: presentation.source, latex: latex)
        #expect(presentation.text.document == fresh.text.document)
        #expect(presentation.substitutions == fresh.substitutions)
        #expect(presentation.images == fresh.images)
        #expect(presentation.spans(activeLine: nil) == fresh.spans(activeLine: nil))
        if case .latex(_, _, let sections) = presentation.text,
           case .latex(_, _, let expected) = fresh.text {
            #expect(sections == expected)
        }
    }
}
