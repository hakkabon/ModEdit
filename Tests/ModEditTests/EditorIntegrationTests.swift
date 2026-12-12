import Testing
import AppKit
@testable import ModEditCore
@testable import ModEditAppKit

@Suite("Editor integration", .serialized)
@MainActor
struct EditorIntegrationTests {

    @Test func textStorageEditUpdatesDocumentIncrementally() throws {
        let harness = makeHarness(text: "alpha βeta")
        let range = (harness.textView.string as NSString).range(of: "βeta")

        harness.textView.textStorage?.replaceCharacters(in: range, with: "日本語")

        #expect(harness.document.content.text == "alpha 日本語")
        #expect(harness.model.textRevision == harness.document.textGeneration)
    }

    @Test func textEditPublishesVersionedLanguageServiceEdit() {
        let harness = makeHarness(text: "var x;")
        let baseVersion = harness.model.textRevision

        harness.textView.textStorage?.replaceCharacters(
            in: NSRange(location: 4, length: 1), with: "name")

        #expect(harness.model.lastSourceEdit?.baseVersion == baseVersion)
        #expect(harness.model.lastSourceEdit?.replacedRange.location == 4)
        #expect(harness.model.lastSourceEdit?.replacedRange.length == 1)
        #expect(harness.model.lastSourceEdit?.replacementLength == 4)
    }

    @Test func utf16ReplacementHandlesEmojiBoundaries() throws {
        let harness = makeHarness(text: "a👩🏽‍💻z")
        let range = (harness.textView.string as NSString).range(of: "👩🏽‍💻")

        harness.textView.textStorage?.replaceCharacters(in: range, with: "🧪")

        #expect(harness.document.content.text == "a🧪z")
    }

    @Test func externalDocumentReplacementIsPulledIntoTextView() {
        let harness = makeHarness(text: "old")
        harness.document.setText("reloaded from disk")

        harness.coordinator.synchronizeFromDocumentIfNeeded()

        #expect(harness.textView.string == "reloaded from disk")
        #expect(harness.document.content.text == "reloaded from disk")
    }

    @Test func formatSwitchUpdatesDocumentAndStartsNewHighlightingPass() {
        let harness = makeHarness(text: "# title")

        harness.model.setFormat(MarkdownFormat())
        harness.coordinator.modelDidChange()

        #expect(harness.document.content.format.id == "markdown")
        #expect(harness.model.format.id == "markdown")
    }

    @Test(arguments: ["pascal", "json", "plainText"])
    func unsupportedInspectorNeverChangesTheSelectedLanguage(formatID: String) throws {
        let harness = makeHarness(text: "program Test;\nbegin\n var i: Integer;\nend.")
        let format: any DocumentFormat = formatID == "plainText" ? PlainTextFormat()
            : try #require(harness.model.registry.format(withID: formatID))
        harness.model.setFormat(format)
        harness.model.showWorkbench = false
        let controller = ModEditWindowController(model: harness.model)
        let toolbar = try #require(controller.window?.toolbar)
        let identifier = NSToolbarItem.Identifier("ModEdit.ToggleWorkbench")
        let item = try #require(controller.toolbar(toolbar, itemForItemIdentifier: identifier,
                                                   willBeInsertedIntoToolbar: false))
        #expect(!controller.validateToolbarItem(item))
        // Even a stale toolbar action must preserve source and language.
        _ = controller.perform(try #require(item.action), with: item)
        #expect(harness.model.format.id == format.id)
        #expect(harness.document.content.format.id == format.id)
        #expect(!harness.model.showWorkbench)
        #expect(harness.textView.string.hasPrefix("program Test;"))
    }

    @Test(arguments: ["pl0", "markdown", "latex"])
    func supportedInspectorTogglesWithoutChangingTheLanguage(formatID: String) throws {
        let harness = makeHarness(text: "source")
        harness.model.setFormat(try #require(harness.model.registry.format(withID: formatID)))
        harness.model.showWorkbench = false
        #expect(harness.model.supportsInspector)
        harness.model.toggleInspector()
        #expect(harness.model.showWorkbench)
        harness.model.toggleInspector()
        #expect(!harness.model.showWorkbench)
        #expect(harness.model.format.id == formatID)
    }

    @Test func pl0DiagnosticsUpdateWithInspectorClosed() async throws {
        let harness = makeHarness(text: "var x; begin x := 1 end")
        harness.model.setFormat(PL0Format())
        #expect(!harness.model.showWorkbench)
        await harness.model.refreshLanguageDiagnostics()
        #expect(harness.model.pl0Visualization?.problemCount == 1)

        let result = try #require(harness.model.languageAnalysis)
        let fix = try #require(result.recoveryEdits.first)
        harness.model.applySuggestedFix(fix, revision: result.revision.rawValue)
        harness.coordinator.fulfillSourceReplacementRequest()
        #expect(harness.textView.string.hasSuffix("end."))
        await harness.model.refreshLanguageDiagnostics()
        #expect(harness.model.pl0Visualization?.problemCount == 0)
    }

    @Test func jsonProblemsAndFixUseSharedEditorSession() async throws {
        let harness = makeHarness(text: "[1,]")
        harness.model.setFormat(JSONFormat())
        await harness.model.refreshLanguageDiagnostics()
        let result = try #require(harness.model.languageAnalysis)
        #expect(!result.diagnostics.isEmpty)
        let fix = try #require(result.recoveryEdits.first)
        harness.model.applySuggestedFix(fix, revision: result.revision.rawValue)
        harness.coordinator.fulfillSourceReplacementRequest()
        #expect(harness.textView.string == "[1]")
        await harness.model.refreshLanguageDiagnostics()
        #expect(harness.model.languageAnalysis?.diagnostics.isEmpty == true)
    }

    @Test(arguments: [("[[1", "]]"), (#"{"😀":[1"#, "]}"), (#"[{"x":1"#, "}]")])
    func jsonClosesNestedContainersInOneEdit(source: String, suffix: String) async throws {
        let harness = makeHarness(text: source)
        harness.model.setFormat(JSONFormat())
        await harness.model.refreshLanguageDiagnostics()
        let result = try #require(harness.model.languageAnalysis)
        let suggestions = harness.model.suggestedReplacements
        #expect(suggestions.count == 1)
        let fix = try #require(suggestions.first { $0.value == suffix }?.key)
        #expect(fix.range.location == source.utf16.count)
        harness.model.applySuggestedFix(fix, revision: result.revision.rawValue)
        harness.coordinator.fulfillSourceReplacementRequest()
        #expect(harness.textView.string == source + suffix)
        await harness.model.refreshLanguageDiagnostics()
        #expect(harness.model.languageAnalysis?.diagnostics.isEmpty == true)
        harness.model.applySuggestedFix(fix, revision: result.revision.rawValue)
        #expect(harness.model.sourceReplacementRequest == nil)
    }

    @Test func oneUndoRestoresBothJSONDelimiters() async throws {
        let source = "[[1"
        let harness = makeHarness(text: source)
        // AppKit supplies the text view's undo manager through its window.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = harness.textView
        window.makeFirstResponder(harness.textView)
        defer { window.contentView = nil }
        harness.model.setFormat(JSONFormat())
        await harness.model.refreshLanguageDiagnostics()
        let fix = try #require(harness.model.suggestedReplacements.first { $0.value == "]]" }?.key)
        harness.model.applySuggestedFix(fix, revision: harness.model.textRevision)
        harness.coordinator.fulfillSourceReplacementRequest()
        #expect(harness.textView.string == "[[1]]")
        let undo = try #require(harness.textView.undoManager)
        undo.undo()
        #expect(harness.textView.string == source)
    }

    @Test func jsonMemberSeparatorRemainsAvailableInsideTheDocument() async throws {
        let harness = makeHarness(text: "[1 2]")
        harness.model.setFormat(JSONFormat())
        await harness.model.refreshLanguageDiagnostics()
        let fix = try #require(harness.model.suggestedReplacements.first { $0.value == "," }?.key)
        harness.model.applySuggestedFix(fix, revision: harness.model.textRevision)
        harness.coordinator.fulfillSourceReplacementRequest()
        await harness.model.refreshLanguageDiagnostics()
        #expect(harness.textView.string == "[1 ,2]")
        #expect(harness.model.languageAnalysis?.diagnostics.isEmpty == true)
    }

    @Test func pl0BuildProblemsClearOnEditAndRebuild() async {
        let harness = makeHarness(text: "begin missing := 1 end.")
        harness.model.setFormat(PL0Format())
        harness.model.showProblems = true
        await harness.model.buildPL0()
        #expect(!harness.model.showWorkbench)
        #expect(harness.model.buildResult?.succeeded == false)
        #expect(harness.model.buildResult?.diagnostics.first?.message.contains("missing") == true)

        let range = NSRange(location: 0, length: (harness.textView.string as NSString).length)
        harness.textView.insertText("var x; begin x := 1 end.", replacementRange: range)
        #expect(harness.model.buildResult == nil)
        await harness.model.buildPL0()
        #expect(harness.model.buildResult?.succeeded == true)
        #expect(harness.model.problemCount == 0)
    }

    @Test func pl0CompletesAndRevealsDeclaration() async throws {
        let harness = makeHarness(text: "var answer; begin ans := 1 end.")
        harness.model.setFormat(PL0Format())
        harness.textView.setSelectedRange(NSRange(location: 21, length: 0))
        let suggestions = await harness.model.completionSuggestions()
        let answer = try #require(suggestions.first { $0.item.label == "answer" })
        harness.model.acceptCompletion(answer)
        harness.coordinator.fulfillSourceReplacementRequest()
        #expect(harness.textView.string == "var answer; begin answer := 1 end.")
        harness.textView.setSelectedRange(NSRange(location: 20, length: 0))
        #expect(await harness.model.goToDefinition())
        #expect(harness.model.revealRequest?.range.location == 4)
    }

    @Test func markdownCompletionUsesTheWholeProviderKeyRangeAndSupportsUndo() async throws {
        let source = "😀 [go][My Alxx]\n\n[My Alpha]: /guide"
        let harness = makeHarness(text: source)
        // Undo is provided by the responder chain of a real AppKit window.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = harness.textView
        window.makeFirstResponder(harness.textView)
        defer { window.contentView = nil }
        harness.model.setFormat(MarkdownFormat())
        let key = (source as NSString).range(of: "My Alxx")
        // A caret in the middle must replace the suffix too. Generic word
        // completion would duplicate "My " and retain the trailing "xx".
        harness.textView.setSelectedRange(NSRange(location: key.location + 5, length: 0))
        let suggestions = await harness.model.completionSuggestions()
        let item = try #require(suggestions.first { $0.item.label == "My Alpha" })
        #expect(item.range == key)
        harness.model.acceptCompletion(item)
        harness.coordinator.fulfillSourceReplacementRequest()
        #expect(harness.textView.string == "😀 [go][My Alpha]\n\n[My Alpha]: /guide")
        let undo = try #require(harness.textView.undoManager)
        undo.undo()
        #expect(harness.textView.string == source)
    }

    @Test func latexForwardReferenceRebindsAfterEdits() async throws {
        let source = "😀 See \\ref{fig:x}.\nText\n\\label{fig:x}"
        let harness = makeHarness(text: source)
        harness.model.setFormat(LaTeXFormat())
        let reference = (source as NSString).range(of: "fig:x")
        let declaration = (source as NSString).range(of: "fig:x", options: .backwards)
        harness.textView.setSelectedRange(NSRange(location: reference.location, length: 0))
        #expect(await harness.model.goToDefinition())
        harness.coordinator.fulfillRevealRequest()
        #expect(harness.textView.selectedRange() == declaration)

        harness.textView.insertText("fig:y", replacementRange: declaration)
        await harness.model.refreshLanguageDiagnostics()
        let missing = try #require(harness.model.languageAnalysis?.diagnostics.first)
        #expect(missing.message == "Unresolved reference ‘fig:x’")
        #expect(missing.range.location == reference.location)
        harness.textView.insertText("fig:y", replacementRange: reference)
        await harness.model.refreshLanguageDiagnostics()
        #expect(harness.model.languageAnalysis?.diagnostics.isEmpty == true)

        let end = (harness.textView.string as NSString).length
        harness.textView.insertText("\n\\label{fig:y}", replacementRange: NSRange(location: end, length: 0))
        harness.textView.setSelectedRange(NSRange(location: reference.location, length: 0))
        #expect(await harness.model.goToDefinition() == false)
        let messages = harness.model.languageAnalysis?.diagnostics.map(\.message)
        #expect(messages == ["Ambiguous reference ‘fig:y’", "Duplicate label ‘fig:y’"])
        harness.textView.insertText("", replacementRange: NSRange(location: end, length: harness.textView.string.utf16.count - end))
        harness.textView.setSelectedRange(NSRange(location: reference.location, length: 0))
        #expect(await harness.model.goToDefinition())
        #expect(harness.model.languageAnalysis?.diagnostics.isEmpty == true)
    }

    @Test func latexLabelExamplesAndIncompleteKeysDoNotBind() async throws {
        let source = """
        % \\label{comment}
        \\verb|\\label{example} \\ref{inline}|
        \\begin{verbatim}
        \\label{example}
        \\ref{literal}
        \\end{verbatim}
        \\ref{example} \\ref{comment}
        \\ref{unfinished
        """
        let harness = makeHarness(text: source)
        harness.model.setFormat(LaTeXFormat())
        await harness.model.refreshLanguageDiagnostics()
        let issues = try #require(harness.model.languageAnalysis?.diagnostics)
        #expect(issues.filter { $0.message.hasPrefix("Unresolved reference") }.map(\.message)
                == ["Unresolved reference ‘example’", "Unresolved reference ‘comment’"])
        #expect(issues.contains { $0.message == "Missing }" })
    }

    @Test func undoFlowsBackIntoPersistedDocument() throws {
        let harness = makeHarness(text: "abc")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = harness.textView
        window.makeFirstResponder(harness.textView)
        harness.textView.setSelectedRange(NSRange(location: 3, length: 0))

        harness.textView.insertText("!", replacementRange: NSRange(location: 3, length: 0))
        #expect(harness.document.content.text == "abc!")
        let undoManager = try #require(harness.textView.undoManager)
        #expect(undoManager.canUndo)

        undoManager.undo()

        #expect(harness.textView.string == "abc")
        #expect(harness.document.content.text == "abc")
    }

    @Test func saveSnapshotContainsLatestIncrementalEdits() throws {
        let harness = makeHarness(text: "first")
        harness.textView.textStorage?.replaceCharacters(
            in: NSRange(location: 5, length: 0), with: " second")

        let snapshot = harness.document.snapshot()

        #expect(snapshot.text == "first second")
        #expect(snapshot.encoding == .utf8)
    }

    @Test func editsNotifyTheDocumentShellForAutosave() {
        let harness = makeHarness(text: "before")
        var changeCount = 0
        harness.model.onTextChange = { changeCount += 1 }

        harness.textView.textStorage?.replaceCharacters(
            in: NSRange(location: 0, length: 6), with: "after")

        #expect(changeCount == 1)
    }

    @Test func cursorLocationIsOneBased() {
        let harness = makeHarness(text: "first\nsecond")

        harness.textView.setSelectedRange(NSRange(location: 9, length: 0))

        #expect(harness.model.cursorLine == 2)
        #expect(harness.model.cursorColumn == 4)
    }

    @Test func endOfBufferStaysOnLastExistingLine() {
        let harness = makeHarness(text: "first\nsecond")

        harness.textView.setSelectedRange(NSRange(location: harness.textView.string.utf16.count,
                                                   length: 0))

        #expect(harness.model.cursorLine == 2)
        #expect(harness.model.cursorColumn == 7)
    }

    @Test func trailingNewlineCreatesARealEmptyLine() {
        let harness = makeHarness(text: "first\n")
        harness.textView.setSelectedRange(NSRange(location: harness.textView.string.utf16.count,
                                                   length: 0))
        #expect(harness.model.cursorLine == 2)
        #expect(harness.model.cursorColumn == 1)
    }

    @Test func sameLineCountDeletionKeepsCursorLineCorrect() {
        let harness = makeHarness(text: "one\ntwo\nthree")

        // Deleting inside the first line does not change the line count, but
        // every later line start shifts one UTF-16 unit left.
        harness.textView.textStorage?.replaceCharacters(
            in: NSRange(location: 2, length: 1), with: "")
        harness.textView.setSelectedRange(NSRange(location: 7, length: 0))

        #expect(harness.document.content.text == "on\ntwo\nthree")
        #expect(harness.model.lineCount == 3)
        #expect(harness.model.cursorLine == 3)
        #expect(harness.model.cursorColumn == 1)
    }

    @Test func sameLineCountInsertionKeepsCursorLineCorrect() {
        let harness = makeHarness(text: "one\ntwo\nthree")

        harness.textView.textStorage?.replaceCharacters(
            in: NSRange(location: 0, length: 0), with: "abcde")
        harness.textView.setSelectedRange(NSRange(location: 13, length: 0))

        #expect(harness.model.lineCount == 3)
        #expect(harness.model.cursorLine == 3)
        #expect(harness.model.cursorColumn == 1)
    }

    @Test func externalReplacementWithSameLineCountRefreshesModel() async {
        let harness = makeHarness(text: "aaa\nbbb\nccc")

        harness.document.setText("a\nbb\nccc")
        harness.coordinator.synchronizeFromDocumentIfNeeded()
        await Task.yield()
        harness.textView.setSelectedRange(NSRange(location: 5, length: 0))

        #expect(harness.textView.string == "a\nbb\nccc")
        #expect(harness.model.lineCount == 3)
        #expect(harness.model.cursorLine == 3)
        #expect(harness.model.cursorColumn == 1)
        #expect(harness.model.textRevision == harness.document.textGeneration)
    }

    @Test func gutterDoesNotInventLineAfterUnterminatedLastRow() {
        let index = LineIndex(text: "one\ntwo\nthree")
        #expect(!index.isLineStart(at: 13))
    }

    @Test func gutterIncludesEmptyRowAfterTrailingNewline() {
        let index = LineIndex(text: "one\ntwo\nthree\n")
        #expect(index.isLineStart(at: 14))
    }

    @Test func carriageReturnDocumentsHaveCorrectFinalPosition() {
        let harness = makeHarness(text: "one\rtwo\rthree")
        harness.textView.setSelectedRange(NSRange(location: harness.textView.string.utf16.count,
                                                   length: 0))
        #expect(harness.model.lineCount == 3)
        #expect(harness.model.cursorLine == 3)
        #expect(harness.model.cursorColumn == 6)
    }

    @Test func gutterCurrentRowFollowsSelection() {
        let harness = makeHarness(text: "one\ntwo\nthree")
        let scrollView = NSScrollView()
        scrollView.documentView = harness.textView
        let gutter = LineNumberRulerView(textView: harness.textView,
                                         scrollView: scrollView,
                                         lineSource: harness.model)
        scrollView.verticalRulerView = gutter

        harness.textView.setSelectedRange(NSRange(location: 5, length: 0))
        #expect(gutter.currentLine == 2)
        harness.textView.setSelectedRange(NSRange(location: 9, length: 0))
        #expect(gutter.currentLine == 3)
    }

    @Test func lineIndexMapsOpenedDocumentRows() {
        let index = LineIndex(text: "one\ntwo\nthree")
        #expect(index.starts == [0, 4, 8])
        #expect(index.lineAndColumn(at: 0).line == 1)
        #expect(index.lineAndColumn(at: 4).line == 2)
        #expect(index.lineAndColumn(at: 8).line == 3)
    }

    @Test func insertedLinesUpdateModelAndForceGutterRedraw() {
        let harness = makeHarness(text: "one")
        let scrollView = NSScrollView()
        scrollView.documentView = harness.textView
        let gutter = LineNumberRulerView(textView: harness.textView,
                                         scrollView: scrollView,
                                         lineSource: harness.model)
        harness.textView.textStorage?.replaceCharacters(
            in: NSRange(location: 3, length: 0), with: "\n\nthree")
        gutter.updateLineCount(harness.model.lineCount)

        #expect(harness.model.lineCount == 3)
        #expect(gutter.displayedLineCount == 3)
    }

    @Test func cleanStateTracksSavedGenerationWithoutHidingNewerEdits() async throws {
        let harness = makeHarness(text: "one")
        harness.textView.textStorage?.replaceCharacters(
            in: NSRange(location: 3, length: 0), with: " two")
        let firstSnapshot = harness.document.snapshot()
        harness.textView.textStorage?.replaceCharacters(
            in: NSRange(location: 7, length: 0), with: " three")

        harness.document.recordSuccessfulWrite(generation: firstSnapshot.generation)
        await Task.yield()
        #expect(harness.model.isDocumentDirty)

        let latestSnapshot = harness.document.snapshot()
        harness.document.recordSuccessfulWrite(generation: latestSnapshot.generation)
        await Task.yield()
        #expect(!harness.model.isDocumentDirty)
    }

    @Test func lineNumberGutterExpandsForMoreDigits() {
        let document = EditorDocument()
        let model = EditorModel(document: document)
        let textView = NSTextView(usingTextLayoutManager: true)
        let scrollView = NSScrollView()
        scrollView.documentView = textView
        let gutter = LineNumberRulerView(textView: textView,
                                         scrollView: scrollView,
                                         lineSource: model)
        let initialWidth = gutter.ruleThickness

        gutter.updateLineCount(10_001)

        #expect(gutter.ruleThickness > initialWidth)
    }

    @Test func markdownForwardReferencesNavigateAndRebindAfterEdits() async throws {
        let source = "😀 [Guide][manual]\r\n\r\n[manual]: /guide\r\n"
        let harness = makeHarness(text: source)
        harness.model.setFormat(MarkdownFormat())
        let reference = (source as NSString).range(of: "Guide")
        let declaration = (source as NSString).range(of: "manual", options: .backwards)
        harness.textView.setSelectedRange(NSRange(location: reference.location, length: 0))
        #expect(harness.model.supportsLanguageQueries)
        #expect(await harness.model.goToDefinition())
        harness.coordinator.fulfillRevealRequest()
        #expect(harness.textView.selectedRange() == declaration)
        harness.textView.insertText("rename", replacementRange: declaration)
        await harness.model.refreshLanguageDiagnostics()
        let diagnostic = try #require(harness.model.languageAnalysis?.diagnostics.first)
        #expect(diagnostic.message == "Unresolved reference ‘manual’")
        #expect(harness.model.suggestedReplacements.isEmpty)
        harness.textView.setSelectedRange(NSRange(location: reference.location, length: 0))
        #expect(await harness.model.goToDefinition() == false)
        let use = (harness.textView.string as NSString).range(of: "manual")
        harness.textView.insertText("rename", replacementRange: use)
        await harness.model.refreshLanguageDiagnostics()
        #expect(harness.model.problemCount == 0)
        harness.textView.setSelectedRange(NSRange(location: reference.location, length: 0))
        #expect(await harness.model.goToDefinition())
        harness.coordinator.fulfillRevealRequest()
        #expect((harness.textView.string as NSString).substring(with: harness.textView.selectedRange()) == "rename")
    }

    @Test func markdownDuplicatesNavigateToFirstDefinitionAndIgnoreLiteralExamples() async throws {
        let source = "[go][key]\n\n[key]: /one\n[KEY]: /two\n\n`[a][missing]` [ordinary]\n"
        let harness = makeHarness(text: source)
        harness.model.setFormat(MarkdownFormat())
        harness.textView.setSelectedRange(NSRange(location: 2, length: 0))
        #expect(await harness.model.goToDefinition())
        harness.coordinator.fulfillRevealRequest()
        let key = (source as NSString).range(of: "[key]:").location + 1
        #expect(harness.textView.selectedRange() == NSRange(location: key, length: 3))
        #expect(harness.model.problemCount == 1)
        #expect(harness.model.languageAnalysis?.diagnostics.first?.severity == .information)
    }

    private func makeHarness(text: String) -> Harness {
        let document = EditorDocument()
        document.setText(text)
        let model = EditorModel(document: document)
        let coordinator = EditorTextView.Coordinator(model: model)
        let textView = NSTextView(usingTextLayoutManager: true)
        textView.allowsUndo = true
        textView.string = model.textSnapshot()
        coordinator.attach(to: textView)
        return Harness(document: document, model: model,
                       coordinator: coordinator, textView: textView)
    }

    private struct Harness {
        let document: EditorDocument
        let model: EditorModel
        let coordinator: EditorTextView.Coordinator
        let textView: NSTextView
    }
}
