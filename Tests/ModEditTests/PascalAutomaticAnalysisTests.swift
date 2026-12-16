import AppKit
import Testing
import UniformTypeIdentifiers
@testable import ModEditCore
@testable import ModEditAppKit

/// Exercise the window's revision-driven task, not just the provider API.
/// Calling refreshLanguageDiagnostics here would hide a broken automatic trigger.
@Suite("Automatic Pascal analysis", .serialized)
@MainActor
struct PascalAutomaticAnalysisTests {
    private let valid = "{😀} program Demo; var x: integer; begin x := 1 end."
    private let invalid = "{😀} program Demo; var x: integer; begin x := 1 end"

    @Test(arguments: [false, true])
    func openingFreshFileAnalyzesWithoutAnEditorCommand(broken: Bool) async throws {
        let source = broken ? invalid : valid
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".pas")
        try source.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let document = ModEditDocument(registry: .standard, formatStore: InMemoryFormatPreferenceStore())
        // Use file-extension detection too: opening a .pas file must not
        // silently analyze it as the fallback language.
        try document.read(from: url, ofType: UTType.plainText.identifier)
        let model = EditorModel(document: document.buffer)
        #expect(model.format.id == "pascal")
        #expect(model.languageAnalysis == nil)
        let controller = ModEditWindowController(model: model)
        defer { controller.close() }
        controller.showWindow(nil)
        try await waitForAnalysis(model)
        #expect(model.languageAnalysis?.languageID == "pascal")
        #expect((model.problemCount > 0) == broken)
        #expect(!model.showWorkbench)
        #expect(!model.isDocumentDirty)
        #expect(model.textSnapshot() == source)
    }

    @Test func pastedBlocksRefreshProblemsAndDiscardStaleDiagnostics() async throws {
        let document = ModEditDocument(registry: .standard, formatStore: InMemoryFormatPreferenceStore())
        try document.read(from: Data(valid.utf8), ofType: UTType.pascalSource.identifier)
        let model = EditorModel(document: document.buffer)
        model.showProblems = true
        let controller = ModEditWindowController(model: model)
        defer { controller.close() }
        controller.showWindow(nil)
        try await waitForAnalysis(model)
        #expect(model.problemCount == 0)
        let view = try #require(textView(in: controller.window?.contentView))
        // A private pasteboard exercises AppKit's plain-text paste reader
        // without replacing the user's clipboard or invoking parser commands.
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        for source in [invalid, valid] {
            let previousRevision = model.textRevision
            view.setSelectedRange(NSRange(location: 0, length: (view.string as NSString).length))
            pasteboard.clearContents()
            pasteboard.setString(source, forType: .string)
            #expect(view.readSelection(from: pasteboard, type: .string))
            #expect(model.textRevision > previousRevision)
            try await waitForAnalysis(model)
            #expect(model.textSnapshot() == source)
            #expect((model.problemCount > 0) == (source == invalid))
            #expect(model.languageAnalysis?.languageID == "pascal")
            #expect(model.showProblems)
            #expect(!model.showWorkbench)
        }
    }

    @Test(arguments: [false, true])
    func declarationOrderCorrectionRestoresTheOrdinaryAuthoringLoop(paste: Bool) async throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples/PascalTrial/DeclarationOrder.pas")
        let misplaced = try String(contentsOf: fixture, encoding: .utf8)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pas")
        try (paste ? valid : misplaced).write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let document = ModEditDocument(registry: .standard, formatStore: InMemoryFormatPreferenceStore())
        try document.read(from: url, ofType: UTType.plainText.identifier)
        let model = EditorModel(document: document.buffer)
        let controller = ModEditWindowController(model: model)
        defer { controller.close() }
        controller.showWindow(nil)
        try await waitForAnalysis(model)
        let view = try #require(textView(in: controller.window?.contentView))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        func pasteSource(_ source: String) throws {
            view.setSelectedRange(NSRange(location: 0, length: (view.string as NSString).length))
            pasteboard.clearContents()
            pasteboard.setString(source, forType: .string)
            try #require(view.readSelection(from: pasteboard, type: .string))
        }
        if paste {
            try pasteSource(misplaced)
            try await waitForAnalysis(model)
        }
        #expect(model.problemCount == 1)
        let issue = try #require(model.languageAnalysis?.diagnostics.first)
        #expect(issue.message.contains("Variable declarations must precede"))
        #expect(issue.range.location == (misplaced as NSString).range(of: "var\n").location)
        #expect(model.languageAnalysis?.recoveryEdits.isEmpty == true)
        view.setSelectedRange((misplaced as NSString).range(of: "Value :="))
        #expect(await model.completionSuggestions().map { $0.item.label } == ["Value"])
        #expect(await model.goToDefinition())
        #expect(model.revealRequest?.range.location == (misplaced as NSString).range(of: "Value: integer").location)
        #expect(model.textSnapshot() == misplaced)

        // Correct only declaration order. Once syntax is trustworthy again,
        // an unknown field must become a real semantic Problem, not stay hidden
        // behind a stale partial-analysis result from the preceding revision.
        let corrected = """
        program DeclarationOrder;
        type TItem = record Value: integer end;
             TItems = array[1..2] of TItem;
        var items: TItems;
        procedure Initialize; begin end;
        begin items[1].Missing := 1 end.
        """
        try pasteSource(corrected)
        try await waitForAnalysis(model)
        #expect(model.problemCount == 1)
        #expect(model.languageAnalysis?.diagnostics.first?.message == "Unknown Pascal record field 'Missing'.")
        view.setSelectedRange((corrected as NSString).range(of: "Missing"))
        let suggestion = try #require(await model.completionSuggestions().first { $0.item.label == "Value" })
        model.acceptCompletion(suggestion)
        let coordinator = try #require(view.delegate as? EditorTextView.Coordinator)
        coordinator.fulfillSourceReplacementRequest()
        try await waitForAnalysis(model)
        #expect(model.textSnapshot() == corrected.replacingOccurrences(of: "Missing", with: "Value"))
        #expect(model.problemCount == 0)
        #expect(model.format.id == "pascal")
        #expect(!model.showWorkbench)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            document.save(to: url, ofType: UTType.pascalSource.identifier, for: .saveOperation) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
        #expect(!model.isDocumentDirty)
        let reopened = ModEditDocument(registry: .standard, formatStore: InMemoryFormatPreferenceStore())
        try reopened.read(from: url, ofType: UTType.plainText.identifier)
        let fresh = EditorModel(document: reopened.buffer)
        let freshController = ModEditWindowController(model: fresh)
        defer { freshController.close() }
        freshController.showWindow(nil)
        try await waitForAnalysis(fresh)
        #expect(fresh.textSnapshot() == model.textSnapshot())
        #expect(fresh.format.id == "pascal")
        #expect(fresh.problemCount == 0)
    }

    private func waitForAnalysis(_ model: EditorModel) async throws {
        // Other window suites share the main actor. This is a liveness
        // deadline, not a latency benchmark; a busy full run can delay the task.
        let deadline = ContinuousClock.now + .seconds(60)
        while model.languageAnalysis?.revision.rawValue != model.textRevision,
              model.languageAnalysisFailure == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.languageAnalysisFailure == nil)
        try #require(model.languageAnalysis?.revision.rawValue == model.textRevision,
                     "The editor must analyze automatically, without a command or inspector")
    }

    private func textView(in view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        if let text = view as? NSTextView { return text }
        return view.subviews.lazy.compactMap { textView(in: $0) }.first
    }
}
