import Testing
import AppKit
import CoreText
@testable import ModEditCore
@testable import ModEditAppKit

@Suite("Rendered editing", .serialized)
@MainActor
struct RenderedEditingTests {

    @Test func hidesMarkupOutsideTheCaretLine() {
        let source = "A **bold** word\n\nsecond\n"
        let harness = makeHarness(text: source, caret: source.utf16.count)
        let marker = (source as NSString).range(of: "**")

        #expect(harness.model.isRenderedEditingActive)
        #expect(isHidden(harness.textView, at: marker.location))
    }

    @Test func latexGlyphsFollowTheCaretWithoutChangingStorage() throws {
        let source = "\\alpha \\textbf{bold}\nsecond"
        let harness = makeHarness(text: source, caret: source.utf16.count)
        harness.model.setFormat(LaTeXFormat())
        harness.model.showsRenderedEditing = true
        harness.coordinator.modelDidChange()
        harness.coordinator.applyRenderedProjection(full: true)
        let font = try #require(harness.textView.font)
        #expect(try glyph(harness.textView, at: 0) == glyph(for: "α", font: font))
        #expect(isHidden(harness.textView, at: 7))
        harness.textView.setSelectedRange(NSRange(location: 0, length: 0))
        harness.coordinator.applyRenderedProjection(full: false)
        #expect(try glyph(harness.textView, at: 0) == glyph(for: "\\", font: font))
        #expect(harness.textView.string == source)
    }

    @Test func movingTheCaretRevealsThatLinesMarkup() {
        let source = "A **bold** word\n\nsecond\n"
        let harness = makeHarness(text: source, caret: source.utf16.count)
        let marker = (source as NSString).range(of: "**")
        #expect(isHidden(harness.textView, at: marker.location))

        harness.textView.setSelectedRange(
            NSRange(location: marker.location, length: 0))

        #expect(!isHidden(harness.textView, at: marker.location))
        #expect(harness.model.cursorLine == 1)

        harness.textView.setSelectedRange(
            NSRange(location: source.utf16.count, length: 0))

        #expect(isHidden(harness.textView, at: marker.location))
    }

    @Test func editingKeepsSourceAndUpdatesTheProjection() {
        let source = "A **bold** word\n\nsecond\n"
        let harness = makeHarness(text: source, caret: 1)

        harness.textView.textStorage?.replaceCharacters(
            in: NSRange(location: 1, length: 0), with: "!")

        let edited = "A! **bold** word\n\nsecond\n"
        #expect(harness.document.content.text == edited)
        #expect(harness.textView.string == edited)

        harness.textView.setSelectedRange(
            NSRange(location: edited.utf16.count, length: 0))
        harness.coordinator.applyRenderedProjection(full: true)
        let marker = (edited as NSString).range(of: "**")
        #expect(isHidden(harness.textView, at: marker.location))
    }

    @Test func middleOfDocumentEditReusesUnchangedBlocksIncrementally() {
        let source = "# Heading\n\nFirst paragraph\n\nSecond paragraph\n"
        let harness = makeHarness(text: source, caret: 11)

        let insertAt = (source as NSString).range(of: "First").location
        harness.textView.textStorage?.replaceCharacters(
            in: NSRange(location: insertAt, length: 0), with: "Updated ")

        let presentation = harness.coordinator.presentationForTesting
        #expect(presentation != nil)
        #expect(presentation?.text.lastReusedBlockIDs.isEmpty == false)
        #expect(presentation?.text.lastRenderedBlockIDs.count == 1)
    }

    @Test func disablingRenderedEditingRestoresSourceHighlighting() {
        let source = "A **bold** word\n\nsecond\n"
        let harness = makeHarness(text: source, caret: source.utf16.count)
        let marker = (source as NSString).range(of: "**")
        #expect(isHidden(harness.textView, at: marker.location))

        harness.model.showsRenderedEditing = false
        harness.coordinator.modelDidChange()
        harness.coordinator.applySourceHighlightingNow()

        #expect(!harness.model.isRenderedEditingActive)
        #expect(!isHidden(harness.textView, at: marker.location))
        #expect(harness.textView.textStorage?.attribute(
            .kern, at: marker.location, effectiveRange: nil) == nil)
    }

    @Test func headingTextIsLargerOutsideTheCaretLine() {
        let source = "# Heading\n\nBody\n"
        let harness = makeHarness(text: source, caret: source.utf16.count)
        let heading = (source as NSString).range(of: "Heading")

        let font = harness.textView.textStorage?
            .attribute(.font, at: heading.location, effectiveRange: nil) as? NSFont

        #expect(font?.pointSize ?? 0 > 13)
    }

    @Test func formatsWithoutRenderedSupportDisableTheMode() {
        let harness = makeHarness(text: "# Heading\n")
        #expect(harness.model.supportsRenderedEditing)

        harness.model.setFormat(PlainTextFormat())

        #expect(!harness.model.supportsRenderedEditing)
        #expect(!harness.model.showsRenderedEditing)
        #expect(!harness.model.isRenderedEditingActive)
    }

    @Test func toggleRenderedEditingTurnsTheModeOnAndOff() {
        let harness = makeHarness(text: "# Heading\n")
        #expect(harness.model.isRenderedEditingActive)

        harness.model.toggleRenderedEditing()
        #expect(!harness.model.showsRenderedEditing)
        #expect(!harness.model.isRenderedEditingActive)

        harness.model.toggleRenderedEditing()
        #expect(harness.model.showsRenderedEditing)
        #expect(harness.model.isRenderedEditingActive)
    }

    @Test func oversizedMarkdownDocumentsAllowRenderedEditing() {
        let text = String(
            repeating: "a",
            count: EditorModel.maximumRenderedEditingLength + 1)
        let document = EditorDocument()
        document.setText(text)
        let model = EditorModel(document: document)
        model.setFormat(MarkdownFormat())

        #expect(model.supportsRenderedEditing)
        #expect(model.canUseRenderedEditing)
        model.toggleRenderedEditing()
        #expect(model.isRenderedEditingActive)
        model.setFormat(LaTeXFormat())
        #expect(!model.canUseRenderedEditing)
    }

    @Test func undoAfterRenderedEditKeepsTheSourceCorrect() throws {
        let harness = makeHarness(text: "abc\n", caret: 3)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = harness.textView
        window.makeFirstResponder(harness.textView)

        harness.textView.insertText(
            "!", replacementRange: NSRange(location: 3, length: 0))
        harness.coordinator.applyRenderedProjection(full: true)
        #expect(harness.document.content.text == "abc!\n")

        let undoManager = try #require(harness.textView.undoManager)
        #expect(undoManager.canUndo)
        undoManager.undo()

        #expect(harness.textView.string == "abc\n")
        #expect(harness.document.content.text == "abc\n")
        harness.coordinator.applyRenderedProjection(full: true)
    }

    @Test func extensionMovesThroughDisplayPositionsAcrossRenderedLines() throws {
        let source = "anchor\n\nA **bold** word.\n\nthird\n"
        let harness = makeHarness(text: source, caret: 0)
        let marker = (source as NSString).range(of: "**")
        let presentation = try #require(harness.coordinator.presentationForTesting)
        let anchorLine = presentation.lineRange(containing: 0)
        let expected = presentation.nextSourceOffset(
            from: marker.location, direction: 1, activeLine: anchorLine)

        // Anchor on the first line and extend the selection end through the
        // rendered paragraph. The visible end must skip the collapsed `**`.
        harness.textView.setSelectedRange(
            NSRange(location: 0, length: marker.location))
        harness.textView.moveRightAndModifySelection(nil)

        #expect(expected == marker.location + 3)
        #expect(NSMaxRange(harness.textView.selectedRange()) == expected)
    }

    @Test func arrowKeysUseTheInstalledRenderedNavigation() {
        let source = "A **bold** word\n\nsecond\n"
        let harness = makeHarness(text: source, caret: 1)

        #expect(harness.textView.renderedNavigation != nil)
        harness.textView.moveRight(nil)
        #expect(harness.textView.selectedRange().location == 2)
    }

    @Test func entitiesUseDisplayGlyphsAndDisplayWidth() throws {
        let source = "&amp;X\n\n&X\n\nlast\n"
        let harness = makeHarness(text: source, caret: source.utf16.count)
        let layout = try #require(harness.textView.layoutManager)
        let container = try #require(harness.textView.textContainer)
        layout.ensureLayout(for: container)

        let entityGlyph = try glyph(harness.textView, at: 0)
        let literalGlyph = try glyph(harness.textView, at: 8)
        #expect(entityGlyph == literalGlyph)

        for offset in 1..<5 {
            let glyphIndex = layout.glyphIndexForCharacter(at: offset)
            #expect(layout.propertyForGlyph(at: glyphIndex).contains(.null))
        }

        // The entity occupies one display cell, so the following `X` starts at
        // the same x position as the literal `&X` on the next line.
        let entityX = layout.location(forGlyphAt: layout.glyphIndexForCharacter(at: 5)).x
        let literalX = layout.location(forGlyphAt: layout.glyphIndexForCharacter(at: 9)).x
        #expect(abs(entityX - literalX) < 0.5)
    }

    @Test func listMarkersAndThematicBreaksUseRenderedGlyphs() throws {
        let source = "- item\n\n---\n\nlast\n"
        let harness = makeHarness(text: source, caret: source.utf16.count)
        let font = try #require(harness.textView.font)

        let bulletGlyph = try glyph(harness.textView, at: 0)
        #expect(bulletGlyph == glyph(for: "•", font: font))
        #expect(bulletGlyph != glyph(for: "-", font: font))

        let rule = (source as NSString).range(of: "---").location
        let ruleGlyph = try glyph(harness.textView, at: rule)
        #expect(ruleGlyph == glyph(for: "─", font: font))
    }

    @Test func caretLineRestoresSourceGlyphs() throws {
        let source = "- item\n\nlast\n"
        let harness = makeHarness(text: source, caret: source.utf16.count)
        let font = try #require(harness.textView.font)

        #expect(try glyph(harness.textView, at: 0) == glyph(for: "•", font: font))

        harness.textView.setSelectedRange(NSRange(location: 0, length: 0))
        harness.coordinator.applyRenderedProjection(full: false)

        #expect(try glyph(harness.textView, at: 0) == glyph(for: "-", font: font))
    }

    @Test func taskCheckboxesUseFallbackFontGlyphs() throws {
        // The monospaced editor font has no unchecked-box glyph. The styler
        // selects a fallback font for the substitution and the layout manager
        // draws the box in that font instead of keeping `[ ]`.
        let source = "- [ ] task\n\nlast\n"
        let harness = makeHarness(text: source, caret: source.utf16.count)
        let marker = (source as NSString).range(of: "[ ]").location
        let presentation = try #require(harness.coordinator.presentationForTesting)
        let substitution = try #require(presentation.substitution(at: marker))
        let storageFont = try #require(harness.textView.textStorage?
            .attribute(.font, at: substitution.sourceRange.lowerBound,
                       effectiveRange: nil) as? NSFont)
        let baseFont = harness.coordinator.theme.baseFont

        #expect(storageFont.fontName != baseFont.fontName)
        #expect(try glyph(harness.textView, at: substitution.sourceRange.lowerBound)
            == glyph(for: "☐", font: storageFont))
        // The source slots after the two display units stay in place as null
        // glyphs, so the checkbox occupies the original marker's width.
        let layout = try #require(harness.textView.layoutManager)
        let nullSlot = layout.glyphIndexForCharacter(at: marker)
        #expect(layout.propertyForGlyph(at: nullSlot).contains(.null))
    }

    @Test func unrenderableSubstitutionsKeepSourceSpelling() throws {
        // U+E000 is a private-use character; no regular font has a glyph for
        // it. The styler must not select LastResort, which would draw a blank
        // box, and the host must keep the source spelling.
        let source = "a&#xE000;b\n\nlast\n"
        let harness = makeHarness(text: source, caret: source.utf16.count)
        let font = try #require(harness.textView.font)
        let marker = (source as NSString).range(of: "&#xE000;").location
        let presentation = try #require(harness.coordinator.presentationForTesting)
        #expect(presentation.substitution(at: marker) != nil)

        #expect(try glyph(harness.textView, at: marker)
            == glyph(for: "&", font: font))
    }

    @Test func editingRemovesStaleSubstitutions() throws {
        let source = "&amp;X\n\nlast\n"
        let harness = makeHarness(text: source, caret: source.utf16.count)
        let font = try #require(harness.textView.font)
        let layout = try #require(harness.textView.layoutManager)

        harness.textView.textStorage?.replaceCharacters(
            in: NSRange(location: 1, length: 3), with: "zzz")
        harness.coordinator.applyRenderedProjection(full: true)

        let edited = "&zzz;X\n\nlast\n"
        #expect(harness.document.content.text == edited)
        #expect(try glyph(harness.textView, at: 1) == glyph(for: "z", font: font))
        let glyphIndex = layout.glyphIndexForCharacter(at: 1)
        #expect(!layout.propertyForGlyph(at: glyphIndex).contains(.null))
    }

    @Test func disablingRenderedEditingRestoresSubstitutedGlyphs() throws {
        let source = "- item\n\nlast\n"
        let harness = makeHarness(text: source, caret: source.utf16.count)
        let font = try #require(harness.textView.font)
        #expect(try glyph(harness.textView, at: 0) == glyph(for: "•", font: font))

        harness.model.showsRenderedEditing = false
        harness.coordinator.modelDidChange()
        harness.coordinator.applySourceHighlightingNow()

        #expect(try glyph(harness.textView, at: 0) == glyph(for: "-", font: font))
    }

    private func glyph(_ textView: NSTextView, at characterIndex: Int) throws -> CGGlyph {
        let layout = try #require(textView.layoutManager)
        let container = try #require(textView.textContainer)
        layout.ensureLayout(for: container)
        return layout.cgGlyph(at: layout.glyphIndexForCharacter(at: characterIndex))
    }

    private func glyph(for character: Character, font: NSFont) -> CGGlyph {
        let units = Array(String(character).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        let font = font as CTFont
        units.withUnsafeBufferPointer { characters in
            glyphs.withUnsafeMutableBufferPointer { buffer in
                _ = CTFontGetGlyphsForCharacters(
                    font, characters.baseAddress!, buffer.baseAddress!,
                    units.count)
            }
        }
        return glyphs[0]
    }

    private func isHidden(_ textView: NSTextView, at location: Int) -> Bool {
        textView.textStorage?.attribute(
            RenderedEditorStyler.hiddenAttribute,
            at: location,
            effectiveRange: nil) != nil
    }

    @Test func inspectorFollowsTheLiveEditInBothEditorModes() async throws {
        for rendered in [false, true] {
            let source = "First paragraph\n\nMiddle paragraph\n\nLast paragraph"
            let harness = makeHarness(text: source)
            harness.model.showsRenderedEditing = rendered
            harness.model.showWorkbench = true
            harness.coordinator.modelDidChange()
            let middle = (source as NSString).range(of: "Middle")
            harness.textView.textStorage?.replaceCharacters(in: middle, with: "Edited")
            let revision = harness.model.textRevision
            for _ in 0..<100 where harness.model.projectionInspection.snapshot?.revision != revision {
                await Task.yield()
            }
            let snapshot = try #require(harness.model.projectionInspection.snapshot)
            #expect(snapshot.revision == revision)
            #expect(snapshot.parsedBlocks == 1)
            #expect(snapshot.parsedRange.lowerBound == middle.location)
            #expect(snapshot.projection.document.source == harness.textView.string)
            harness.model.showWorkbench = false
            #expect(harness.model.projectionInspection.snapshot == nil)
        }
    }

    @Test func switchingFormatsDuringCompositionPreservesMarkedText() async throws {
        let harness = makeHarness(text: "one **two**")
        let view = harness.textView
        harness.model.showsRenderedEditing = false
        harness.coordinator.modelDidChange()
        view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0),
                           replacementRange: NSRange(location: 0, length: 3))
        try #require(view.hasMarkedText())
        let marked = view.markedRange()
        let storage = try #require(view.textStorage)
        // A full highlight pass replaces the attributes dictionary. Use a
        // sentinel so this also detects repainting that leaves the text intact.
        let key = NSAttributedString.Key("composition-test")
        storage.addAttribute(key, value: "marked", range: marked)
        harness.model.setFormat(HTMLFormat())
        harness.coordinator.modelDidChange()
        try await Task.sleep(for: .milliseconds(150))
        #expect(view.hasMarkedText())
        #expect(storage.attribute(key, at: marked.location, effectiveRange: nil) as? String == "marked")
        view.unmarkText()
        for _ in 0..<100 {
            if storage.attribute(key, at: marked.location, effectiveRange: nil) == nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(storage.attribute(key, at: marked.location, effectiveRange: nil) == nil)
        #expect(harness.document.content.text == "かな **two**")
    }

    private func makeHarness(text: String, caret: Int? = nil) -> Harness {
        let document = EditorDocument()
        document.setText(text)
        let model = EditorModel(document: document)
        model.setFormat(MarkdownFormat())
        let coordinator = EditorTextView.Coordinator(model: model)
        let textView = EditorNSTextView(
            frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        textView.allowsUndo = true
        textView.string = model.textSnapshot()
        coordinator.attach(to: textView)
        model.showsRenderedEditing = true
        coordinator.modelDidChange()
        if let caret {
            textView.setSelectedRange(NSRange(location: caret, length: 0))
        }
        coordinator.applyRenderedProjection(full: true)
        return Harness(document: document, model: model,
                       coordinator: coordinator, textView: textView)
    }

    private struct Harness {
        let document: EditorDocument
        let model: EditorModel
        let coordinator: EditorTextView.Coordinator
        let textView: EditorNSTextView
    }
}
