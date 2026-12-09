import AppKit
import Testing
@testable import ModEditCore
@testable import ModEditAppKit

struct EditorSyntaxEditingTests {
    @Test func expansionGrowsThroughSyntaxAndStopsAtDocument() {
        let source = "var x; begin x := (1 + 2) end."
        let syntax = EditorSyntaxRanges(source: source, format: "pl0")
        var selected = NSRange(location: (source as NSString).range(of: "1").location, length: 0)
        var lengths: [Int] = []
        while let next = syntax.expanded(selected) {
            #expect(next.location <= selected.location && NSMaxRange(next) >= NSMaxRange(selected))
            #expect(next.length > selected.length)
            lengths.append(next.length)
            selected = next
        }
        #expect(lengths.count >= 3)
        #expect(selected == NSRange(location: 0, length: source.utf16.count))
    }

    @Test func latexSectionsAndGroupsHaveNestedSelectionRanges() {
        let source = "\\section{First}\n\\textbf{two\nlines}\n\\section{Second}\ntail"
        let syntax = EditorSyntaxRanges(source: source, format: "latex")
        let offset = (source as NSString).range(of: "two").location
        #expect(syntax.expanded(NSRange(location: offset, length: 3)) != nil)
        #expect(syntax.folds.contains {
            NSMaxRange($0) == (source as NSString).range(of: "\\section{Second}").location
        })
        #expect(EditorSyntaxRanges(source: "\\textbf{unfinished", format: "latex").folds.isEmpty)
    }

    @Test @MainActor func foldingChangesGlyphsAndEditsRevealTheSource() throws {
        let source = "begin\n  begin\n  end\nend."
        let document = EditorDocument()
        document.setText(source)
        let model = EditorModel(document: document)
        model.setFormat(PL0Format())
        let view = EditorNSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        view.string = source
        let coordinator = EditorTextView.Coordinator(model: model)
        coordinator.attach(to: view)
        let layout = try #require(view.layoutManager)
        let container = try #require(view.textContainer)
        layout.ensureLayout(for: container)
        let expandedHeight = layout.usedRect(for: container).height
        model.foldSyntax()
        coordinator.modelDidChange()
        coordinator.fulfillRevealRequest()
        let folded = try #require(model.foldedSourceRanges.first)
        layout.ensureLayout(for: container)
        #expect(layout.usedRect(for: container).height < expandedHeight)
        let glyph = layout.glyphIndexForCharacter(at: folded.location)
        #expect(layout.propertyForGlyph(at: glyph).contains(.null))
        #expect(view.string == source && model.textSnapshot() == source)
        view.insertText(" ", replacementRange: NSRange(location: 0, length: 0))
        coordinator.modelDidChange()
        #expect(model.foldedSourceRanges.isEmpty)
        #expect(model.textSnapshot() == " " + source)
        layout.ensureLayout(for: container)
        #expect(layout.usedRect(for: container).height >= expandedHeight)
    }
}
