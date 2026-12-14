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
