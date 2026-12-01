import Foundation
import LaTeXLanguage
import RenderedText
import Testing
@testable import ModEditCore

@Suite struct LaTeXProjectionTests {
    @Test func nestedGroupsAndFractionsShareThePreviewProjection() throws {
        let source = #"\textbf{a {b} \emph{c}} $\frac{\alpha}{2}$"#
        let editor = try RenderedEditorPresentation(source: source, latex: true)
        #expect(editor.text.document.displayText == "a b c α/2")
        #expect(editor.spans(activeLine: nil).contains {
            $0.displayText == "c" && $0.attributes.isStrong && $0.attributes.isEmphasis
        })
        let caretSpans = editor.spans(activeLine: editor.lineRange(containing: 0))
        #expect(caretSpans.allSatisfy { $0.isRaw })
        #expect(LaTeXHTML.render(source).contains("<strong>a b <em>c</em></strong>"))
        #expect(LaTeXHTML.render(source).contains("<mfrac>"))
    }

    @Test func unfinishedGroupsRecoverAndRepairAfterAnEdit() throws {
        let source = "😀 \\textbf{bold\nnext"
        let lineEnd = (source as NSString).range(of: "\n").location
        var parser = try LaTeXParser()
        #expect(parser.parse(source).repairs == [.insert("}", at: lineEnd)])
        var editor = try RenderedEditorPresentation(source: source, latex: true)
        #expect(editor.spans(activeLine: nil).contains { $0.displayText == "next" && !$0.attributes.isStrong })
        try editor.apply(.init(range: lineEnd..<lineEnd, replacement: "}"))
        let fresh = try RenderedEditorPresentation(source: editor.source, latex: true)
        #expect(editor.text.document == fresh.text.document)
        #expect(parser.parse(editor.source, edit: lineEnd..<lineEnd, replacementLength: 1).repairs.isEmpty)
    }

    @Test func bundledSessionPublishesApplicableRepairs() async throws {
        let session = BundledFormatLanguageProvider(format: LaTeXFormat()).makeToolingSession()
        let source = #"\begin{align}$x"#
        let result = try await session.analyze(.init(text: source, revision: .init(1)), change: nil)
        #expect(result.diagnostics.count == 2)
        #expect(result.recoveryEdits.map(\.diagnosticID) == result.diagnostics.map(\.id))
        let repaired = try await session.analyze(.init(text: source + #"$\end{align}"#, revision: .init(2)), change: nil)
        #expect(repaired.recoveryEdits.isEmpty)
    }

    @Test func environmentsAndMathReportMissingClosers() throws {
        var parser = try LaTeXParser()
        let source = #"\begin{align}$\alpha"#
        #expect(parser.parse(source).repairs == [.insert("$", at: source.utf16.count),
                                                .insert(#"\end{align}"#, at: source.utf16.count)])
    }
}
