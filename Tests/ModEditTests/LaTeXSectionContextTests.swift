import AppKit
import Combine
import Testing
@testable import ModEditCore
@testable import ModEditAppKit

struct LaTeXSectionContextTests {
    @Test func contextFollowsHierarchyAndEndsAtSiblingSections() throws {
        let source = "😀\n\\section{One}\nbody\n\\subsection{Two}\nbody\n\\subsubsection{Three}\nbody\n\\section{Four}\nbody"
        guard case .latex(_, _, let sections) = try EditorProjection.latex(source: source) else {
            Issue.record("Expected LaTeX sections"); return
        }
        #expect(LaTeXSectionContext.path(in: sections, at: 0).isEmpty)
        for (index, expected) in [["One"], ["One", "Two"], ["One", "Two", "Three"], ["Four"]].enumerated() {
            #expect(LaTeXSectionContext.path(in: sections, at: sections[index].range.lowerBound).map(\.title) == expected)
        }
        #expect(LaTeXSectionContext.path(in: sections, at: source.utf16.count).map(\.title) == ["Four"])
    }

    @Test @MainActor func contextIsAvailableWithoutTheInspectorAndNavigationIsRevisionChecked() async throws {
        let source = "😀\n\\section{One}\n\\subsection{Two}\nbody"
        let document = EditorDocument()
        document.setText(source)
        let model = EditorModel(document: document)
        model.setFormat(LaTeXFormat())
        let view = EditorNSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
        view.string = source
        let coordinator = EditorTextView.Coordinator(model: model)
        coordinator.attach(to: view)
        coordinator.modelDidChange()
        for _ in 0..<200 where model.projectionInspection.snapshot == nil { await Task.yield() }
        let snapshot = try #require(model.projectionInspection.snapshot)
        #expect(!model.showWorkbench)
        guard case .latex(_, _, let sections) = snapshot.projection else { Issue.record("Expected sections"); return }
        model.showWorkbench = true
        model.showWorkbench = false
        #expect(model.projectionInspection.snapshot != nil)
        model.revealLaTeXSection(sections[1], revision: snapshot.revision)
        coordinator.fulfillRevealRequest()
        #expect((view.string as NSString).substring(with: view.selectedRange()) == #"\subsection{Two}"#)
        view.insertText("earlier\n", replacementRange: NSRange(location: 0, length: 0))
        model.revealLaTeXSection(sections[1], revision: snapshot.revision)
        #expect(model.revealRequest == nil)
        model.setFormat(PlainTextFormat())
        #expect(model.projectionInspection.snapshot == nil)
        #expect(!model.inspectsProjection)
    }

    @Test @MainActor func scrollStateDoesNotRepublishTheEditorRoot() {
        let document = EditorDocument()
        document.setText("body\nbody")
        let model = EditorModel(document: document)
        var changes = 0
        let observer = model.objectWillChange.sink { changes += 1 }
        model.updateVisibleSourceOffset(5)
        #expect(model.visibleSourceOffset == 5)
        #expect(changes == 0)
        model.updateVisibleSourceOffset(Int.max)
        #expect(model.visibleSourceOffset == document.textLength)
        withExtendedLifetime(observer) {}
    }

    @Test @MainActor func scrollingUpdatesContextWithoutMovingSelection() throws {
        let source = "\\section{One}\n" + String(repeating: "body\n", count: 80) + "\\subsection{Two}\n" + String(repeating: "body\n", count: 80)
        let document = EditorDocument()
        document.setText(source)
        let model = EditorModel(document: document)
        model.setFormat(LaTeXFormat())
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 180))
        let view = EditorNSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 4000))
        view.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        view.string = source
        scroll.documentView = view
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scroll
        defer { window.close() }
        #expect(window.makeFirstResponder(view))
        let coordinator = EditorTextView.Coordinator(model: model)
        coordinator.attach(to: view)
        view.setSelectedRange(NSRange(location: 2, length: 0))
        let layout = try #require(view.layoutManager)
        let container = try #require(view.textContainer)
        layout.ensureLayout(for: container)
        let offset = (source as NSString).range(of: #"\subsection"#).location
        let glyph = layout.glyphIndexForCharacter(at: offset)
        let rect = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: rect.minY + view.textContainerOrigin.y + 20))
        coordinator.updateViewportLocation()
        #expect(model.visibleSourceOffset >= offset)
        #expect(view.selectedRange() == NSRange(location: 2, length: 0))
        #expect(window.firstResponder === view)
        #expect(model.revealRequest == nil)
        #expect(!model.showWorkbench)
    }
}
