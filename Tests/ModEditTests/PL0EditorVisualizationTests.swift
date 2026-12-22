import AppKit
import PL0Language
import IncrementalParsing
import Testing
@testable import ModEditCore
@testable import ModEditAppKit

@Suite("PL/0 editor visualization", .serialized)
@MainActor
struct PL0EditorVisualizationTests {
    @Test func parseResultProjectsProblemsAndBothRecoveryKinds() {
        // Exercise parser repairs with lexically valid garbage. Lexical faults
        // may provide diagnostics without a validated insertion/deletion repair.
        let result = PL0Frontend().parse(SourceSnapshot(
            version: 7, text: "var x; begin 123; if odd x x := 2 end."))
        let visualization = PL0EditorVisualization(result: result)

        #expect(visualization.version == 7)
        #expect(visualization.problemCount == result.diagnostics.count)
        #expect(visualization.recoveryCount == result.recovery.events.count)
        #expect(visualization.annotations.contains { $0.kind == .error })
        #expect(visualization.annotations.contains { $0.kind == .missingToken })
        #expect(visualization.annotations.contains { $0.kind == .skippedToken })
    }

    @Test func modelRejectsStaleResultsAndClearsMarkersOnEdit() throws {
        let harness = makeHarness(text: "var x; if odd x x := 1.")
        let firstVersion = harness.model.textRevision
        let first = PL0Frontend().parse(SourceSnapshot(
            version: firstVersion, text: harness.model.textSnapshot()))

        harness.model.publishPL0Visualization(first)
        #expect(harness.model.pl0Visualization?.version == firstVersion)

        let length = (harness.model.textSnapshot() as NSString).length
        harness.model.applyTextEdit(editedRange: NSRange(location: length, length: 1),
                                    delta: 1, replacement: " ")
        #expect(harness.model.pl0Visualization == nil)

        harness.model.publishPL0Visualization(first)
        #expect(harness.model.pl0Visualization == nil)
    }

    @Test func temporaryAttributesVisualizeProblemsWithoutChangingStorage() throws {
        let source = "var x; begin 123; if odd x x := 1 end."
        let harness = makeHarness(text: source)
        let result = PL0Frontend().parse(SourceSnapshot(
            version: harness.model.textRevision, text: source))
        harness.model.publishPL0Visualization(result)

        harness.coordinator.refreshParserVisualization()

        let diagnostic = try #require(result.diagnostics.first)
        let index = min(diagnostic.range.location, (source as NSString).length - 1)
        let underline = harness.textView.layoutManager?.temporaryAttribute(
            .underlineStyle, atCharacterIndex: index, effectiveRange: nil)
        #expect(underline != nil)

        let missing = try #require(result.recovery.events.first {
            if case .insert = $0.action { true } else { false }
        })
        let missingIndex = min(missing.action.range.location,
                               (source as NSString).length - 1)
        #expect(harness.textView.layoutManager?.temporaryAttribute(
            .backgroundColor, atCharacterIndex: missingIndex,
            effectiveRange: nil) != nil)

        let skipped = try #require(result.recovery.events.first {
            if case .delete = $0.action { true } else { false }
        })
        #expect(harness.textView.layoutManager?.temporaryAttribute(
            .strikethroughStyle, atCharacterIndex: skipped.action.range.location,
            effectiveRange: nil) != nil)
        #expect(harness.textView.string == source)
        #expect(harness.textView.textStorage?.editedMask.contains(.editedCharacters) == false)

        harness.textView.textStorage?.replaceCharacters(
            in: NSRange(location: 0, length: 0), with: " ")
        harness.coordinator.refreshParserVisualization()
        #expect(harness.textView.layoutManager?.temporaryAttribute(
            .strikethroughStyle,
            atCharacterIndex: skipped.action.range.location + 1,
            effectiveRange: nil) == nil)
        #expect(harness.textView.layoutManager?.temporaryAttribute(
            .backgroundColor, atCharacterIndex: missingIndex + 1,
            effectiveRange: nil) == nil)
    }

    @Test func revealRequestSelectsAndClampsTheSourceRange() {
        let harness = makeHarness(text: "begin call p end.")

        harness.model.revealSourceRange(SourceRange(location: 6, length: 6))
        harness.coordinator.fulfillRevealRequest()
        #expect(harness.textView.selectedRange() == NSRange(location: 6, length: 6))

        harness.model.revealSourceRange(SourceRange(location: 10_000, length: 5))
        harness.coordinator.fulfillRevealRequest()
        #expect(harness.textView.selectedRange().location
                == (harness.textView.string as NSString).length)
        #expect(harness.textView.selectedRange().length == 0)
    }

    @Test func backspaceWithVisibleDiagnosticSurvivesTextKitRedraw() async throws {
        let source = "var x; begin x := 1 end"
        let harness = makeHarness(text: source)
        harness.textView.frame = NSRect(x: 0, y: 0, width: 400, height: 160)
        await harness.model.refreshLanguageDiagnostics()
        harness.coordinator.refreshParserVisualization()
        let end = (source as NSString).length
        #expect(harness.textView.layoutManager?.temporaryAttribute(
            .underlineStyle, atCharacterIndex: end - 1, effectiveRange: nil) != nil)

        harness.textView.setSelectedRange(NSRange(location: end, length: 0))
        harness.textView.deleteBackward(nil)
        #expect(harness.textView.string == String(source.dropLast()))
        #expect(harness.document.content.text == harness.textView.string)

        let bounds = harness.textView.bounds
        let bitmap = try #require(harness.textView.bitmapImageRepForCachingDisplay(in: bounds))
        harness.textView.cacheDisplay(in: bounds, to: bitmap)
        await harness.model.refreshLanguageDiagnostics()
        harness.coordinator.refreshParserVisualization()
        harness.textView.cacheDisplay(in: bounds, to: bitmap)
        #expect(harness.model.pl0Visualization?.version == harness.model.textRevision)
    }

    @Test func formatterReplacementFlowsThroughTheLiveTextViewOnce() async throws {
        let source = "var x;begin x:=1 end."
        let harness = makeHarness(text: source)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = harness.textView
        window.makeFirstResponder(harness.textView)
        let formatted = try PL0Formatter().format(source)

        #expect(harness.model.canFormatDocument)
        try await harness.model.formatDocument()
        harness.coordinator.modelDidChange()
        let generation = harness.model.textRevision

        #expect(harness.textView.string == formatted)
        #expect(harness.document.content.text == formatted)
        #expect(harness.model.isDocumentDirty)
        #expect(harness.model.sourceReplacementRequest == nil)

        harness.coordinator.modelDidChange()
        #expect(harness.model.textRevision == generation)

        let undoManager = try #require(harness.textView.undoManager)
        #expect(undoManager.canUndo)
        undoManager.undo()
        #expect(harness.textView.string == source)
        #expect(harness.document.content.text == source)
        harness.model.setFormat(PlainTextFormat())
        #expect(!harness.model.canFormatDocument)
        try await harness.model.formatDocument()
        #expect(harness.model.sourceReplacementRequest == nil)
    }

    @Test func latexRecoveryDrawsGhostsWithoutAddingCharactersOrUndo() async throws {
        let source = "😀 $x"
        let harness = makeHarness(text: source)
        harness.model.setFormat(LaTeXFormat())
        let view = harness.textView
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 150),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        await harness.model.refreshLanguageDiagnostics()
        harness.coordinator.refreshParserVisualization()
        #expect(view.recoveryInsertions.map(\.spelling) == ["$"])
        #expect(view.recoveryInsertions.map(\.offset) == [source.utf16.count])
        func pixels() throws -> Data? {
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            return bitmap.representation(using: .png, properties: [:])
        }
        let drawn = try pixels()
        view.recoveryInsertions = []
        let cleared = try pixels()
        #expect(drawn != cleared)
        #expect(view.string == source)
        #expect(view.undoManager?.canUndo != true)
    }

    @Test func middleOfLineReservesRoomForLiteralRepairsOnly() throws {
        let harness = makeHarness(text: "var x begin end.")
        let view = harness.textView
        let layout = try #require(view.layoutManager)
        let container = try #require(view.textContainer)
        func height() -> CGFloat {
            layout.ensureLayout(for: container)
            return layout.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil).height
        }
        let normal = height()
        let baseline = layout.location(forGlyphAt: 0).y
        let marker = try #require(PL0EditorVisualization.Insertion("'semicolon'", at: 5))
        #expect(marker.spelling == ";")
        #expect(PL0EditorVisualization.Insertion("identifier", at: 0) == nil)
        view.recoveryInsertions = [marker]
        #expect(height() >= normal + view.ghostLaneHeight - 1)
        #expect(layout.location(forGlyphAt: 0).y == baseline)
        let hint = try #require(view.recoveryHintRect(at: 5, label: "insert ;"))
        #expect(hint.minY >= normal + view.textContainerOrigin.y - 1)
        view.recoveryInsertions = []
        #expect(height() == normal)
    }

    @Test func offscreenAndTrailingNewlineGhostsStayAtTheirSourceLine() throws {
        let source = Array(repeating: "var name;", count: 40).joined(separator: "\n") + "\n"
        let harness = makeHarness(text: source)
        let view = harness.textView
        let layout = try #require(view.layoutManager)
        let container = try #require(view.textContainer)
        container.containerSize = NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let first = try #require(view.recoveryHintRect(at: 0, label: "insert :="))
        let eof = try #require(view.recoveryHintRect(at: source.utf16.count, label: "insert ."))
        #expect(eof.minY > first.maxY + 100)
        #expect(eof.minY >= layout.extraLineFragmentRect.minY + view.textContainerOrigin.y - 1)
        #expect(view.recoveryHintRect(at: source.utf16.count + 1, label: "insert .") == nil)
        view.foldedSourceRanges = [NSRange(location: 0, length: 10)]
        #expect(view.recoveryHintRect(at: 5, label: "insert :=") == nil)
        #expect(view.string == source)
        #expect(view.undoManager?.canUndo != true)
    }

    private func makeHarness(text: String) -> Harness {
        let document = EditorDocument()
        document.setText(text)
        let model = EditorModel(document: document)
        model.setFormat(PL0Format())
        let coordinator = EditorTextView.Coordinator(model: model)
        let textView = EditorNSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 150))
        textView.allowsUndo = true
        textView.string = text
        coordinator.attach(to: textView)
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

extension PL0EditorVisualizationTests {
    @Test func literalSpacesInRepairsDoNotPermitCategoriesOrNewlines() {
        #expect(PL0EditorVisualization.Insertion("  |  |", at: 4)?.spelling == "  |  |")
        for value in ["identifier", "missing value", "   ", "|\n|", "|\t|"] {
            #expect(PL0EditorVisualization.Insertion(value, at: 4) == nil)
        }
    }
}


extension PL0EditorVisualizationTests {
    @Test func validatedLineDelimiterRepairsUseVisibleReturnGlyphs() {
        let repair = LanguageProviderRecoveryEdit(action: .insert(terminal: "----\r\n", atUTF16Offset: 4), diagnosticID: "closer")
        let analysis = LanguageProviderAnalysis(languageID: "asciidoc", revision: .init(1), recoveryEdits: [repair])
        #expect(PL0EditorVisualization(analysis: analysis).insertions.isEmpty)
        let projection = PL0EditorVisualization(analysis: analysis, insertionReplacements: [repair: "----\r\n"])
        #expect(projection.insertions.map(\.spelling) == ["----↵"])
        #expect(projection.insertions.first?.offset == 4)
    }
}
