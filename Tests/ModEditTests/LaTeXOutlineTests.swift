import AppKit
import Testing
@testable import ModEditCore
@testable import ModEditAppKit

struct LaTeXOutlineTests {
    @Test func outlineUsesSectionNodesAndUTF16Ranges() throws {
        let source = """
        😀
        % \\section{Comment}
        \\section*{One \\emph{two}}
        \\begin{verbatim}
        \\section{Literal}
        \\end{verbatim}
        \\subsection{One two}
        \\subsubsection{Unfinished
        next line
        """
        guard case .latex(_, _, let sections) = try EditorProjection.latex(source: source) else {
            Issue.record("Expected a LaTeX projection")
            return
        }
        #expect(sections.map(\.title) == ["One two", "One two", "Unfinished"])
        #expect(sections.map(\.level) == [0, 1, 2])
        #expect(sections.map { (source as NSString).substring(with: NSRange($0.range)) } ==
                [#"\section*{One \emph{two}}"#, #"\subsection{One two}"#, #"\subsubsection{Unfinished"#])
    }

    @Test @MainActor func outlineNavigatesInSourceModeAndRejectsStaleRanges() async throws {
        let document = EditorDocument()
        document.setText("😀\n\\section{Introduction}")
        let model = EditorModel(document: document)
        model.setFormat(LaTeXFormat())
        model.showWorkbench = true
        model.showsRenderedEditing = false
        let view = EditorNSTextView(frame: .zero)
        view.string = model.textSnapshot()
        let coordinator = EditorTextView.Coordinator(model: model)
        coordinator.attach(to: view)
        coordinator.modelDidChange()
        for _ in 0..<100 where model.projectionInspection.snapshot == nil { await Task.yield() }
        let snapshot = try #require(model.projectionInspection.snapshot)
        guard case .latex(_, _, let sections) = snapshot.projection else {
            Issue.record("Expected the live LaTeX outline")
            return
        }
        let section = try #require(sections.first)
        model.revealLaTeXSection(section, revision: snapshot.revision)
        coordinator.fulfillRevealRequest()
        #expect((view.string as NSString).substring(with: view.selectedRange()) == #"\section{Introduction}"#)
        view.textStorage?.replaceCharacters(in: NSRange(location: 0, length: 0), with: "Earlier ")
        model.revealLaTeXSection(section, revision: snapshot.revision)
        #expect(model.revealRequest == nil)
    }

    @Test func editsMoveRenameAndRemoveHeadings() throws {
        var projection = try EditorProjection.latex(source: "\\section{A}\n\\section{")
        let end = projection.document.source.utf16.count
        for (range, replacement) in [(end..<end, "B}"), (0..<0, "😀\n"), (3..<15, "")] {
            _ = try projection.apply(.init(range: range, replacement: replacement))
            guard case .latex(_, _, let incremental) = projection,
                  case .latex(_, _, let fresh) = try EditorProjection.latex(source: projection.document.source) else {
                Issue.record("Expected a LaTeX projection")
                return
            }
            #expect(incremental == fresh)
        }
        guard case .latex(_, _, let remaining) = projection else { return }
        #expect(remaining.map(\.title) == ["B"])
    }
}
