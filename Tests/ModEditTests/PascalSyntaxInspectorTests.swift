import AppKit
import IncrementalParsing
import LanguageTooling
import Parser
import Testing
import UniformTypeIdentifiers
@testable import ModEditCore
@testable import ModEditAppKit

@MainActor
struct PascalSyntaxInspectorTests {
    @Test func nativeCSTSelectionIsReadOnlyAndUsesOriginalUTF16Ranges() async throws {
        let source = "{😀}\nprogram Test; procedure Tick(); begin end; begin Tick() end."
        let document = EditorDocument()
        document.setText(source)
        let model = EditorModel(document: document)
        model.setFormat(PascalFormat())
        model.showWorkbench = true
        let coordinator = EditorTextView.Coordinator(model: model)
        let editor = NSTextView()
        editor.string = source
        coordinator.attach(to: editor)
        let revision = model.textRevision
        await model.refreshLanguageDiagnostics()
        let syntax = try #require(model.syntaxInspection)
        #expect(syntax.coverage == .complete)
        #expect(syntax.rows.contains { $0.label == "program" })
        let terminal = try #require(syntax.rows.first { $0.lexeme == "Test" })
        model.revealSyntax(terminal.range, revision: syntax.revision)
        coordinator.fulfillRevealRequest()
        #expect(editor.selectedRange() == (source as NSString).range(of: "Test"))
        #expect(model.textRevision == revision)
        #expect(document.text == source)
        #expect(editor.string == source)
        #expect(model.format.id == "pascal")
    }

    @Test(arguments: [false, true])
    func recoveredInspectionLinksVirtualAndDeletedTerminalsToOriginalSource(deletion: Bool) async throws {
        let source = "{😀} program Test; begin end" + (deletion ? " +." : "")
        let document = EditorDocument()
        document.setText(source)
        let model = EditorModel(document: document)
        model.setFormat(PascalFormat())
        model.showWorkbench = true
        await model.refreshLanguageDiagnostics()
        let syntax = try #require(model.syntaxInspection)
        #expect(syntax.coverage == .recovered)
        #expect(model.problemCount > 0)
        let range: SourceRange
        if deletion {
            range = try #require(syntax.deletedRanges.first)
            #expect(range.location == (source as NSString).range(of: "+").location)
            #expect(!syntax.rows.contains { $0.lexeme == "+" })
        } else {
            let missing = try #require(syntax.rows.first { $0.missing })
            range = missing.range
            #expect(range.location == source.utf16.count && range.length == 0)
            #expect(missing.lexeme == nil)
        }
        model.revealSyntax(range, revision: syntax.revision)
        #expect(model.revealRequest?.range == range)
        #expect(document.text == source)
    }

    @Test func partialSyntaxIsLabeledAndOldRowsCannotRevealAfterAnEdit() async throws {
        let document = EditorDocument()
        document.setText("program Test; begin @")
        let model = EditorModel(document: document)
        model.setFormat(PascalFormat())
        model.showWorkbench = true
        await model.refreshLanguageDiagnostics()
        let syntax = try #require(model.syntaxInspection)
        #expect(syntax.coverage == .partial)
        let row = try #require(syntax.rows.first)
        model.applyTextEdit(editedRange: NSRange(location: 0, length: 1), delta: 1, replacement: " ")
        #expect(model.syntaxInspection == nil)
        model.revealSyntax(row.range, revision: syntax.revision)
        #expect(model.revealRequest == nil)
        await model.refreshLanguageDiagnostics()
        #expect(model.syntaxInspection?.revision.rawValue == model.textRevision)
        model.setFormat(PlainTextFormat())
        #expect(model.syntaxInspection == nil)
        #expect(!model.supportsInspector)
    }

    @Test func inspectionUsesTheAnalyzedSessionAndDoesNotParseWhileHidden() async throws {
        let session = InspectionTestSession()
        let model = makeModel(session)
        await model.refreshLanguageDiagnostics()
        #expect(await session.analysisCount == 1)
        #expect(await session.inspectionCount == 0)
        model.showWorkbench = true
        await model.refreshSyntaxInspection()
        #expect(model.syntaxInspection != nil)
        #expect(await session.analysisCount == 1)
        #expect(await session.inspectionCount == 1)
        await model.refreshLanguageDiagnostics()
        #expect(await session.analysisCount == 1)
    }

    @Test func lateInspectionCannotRestoreATreeAfterTheLanguageChanges() async throws {
        let session = InspectionTestSession(hold: true)
        let model = makeModel(session)
        await model.refreshLanguageDiagnostics()
        model.showWorkbench = true
        let query = Task { await model.refreshSyntaxInspection() }
        await session.waitForInspection()
        model.setFormat(PlainTextFormat())
        await session.release()
        await query.value
        #expect(model.syntaxInspection == nil)
        #expect(model.syntaxInspectionFailure == nil)
        #expect(model.format.id == "plaintext")
    }

    private func makeModel(_ session: InspectionTestSession) -> EditorModel {
        let provider = InspectionTestProvider(session: session)
        let registry = FormatRegistry(providers: [provider],
            fallbackProvider: BundledFormatLanguageProvider(format: PlainTextFormat()))
        let document = EditorDocument(registry: registry)
        document.setText("x")
        let model = EditorModel(document: document, registry: registry)
        model.setFormat(provider.documentFormat)
        return model
    }
}

private struct InspectionTestFormat: DocumentFormat {
    let id = "inspection-test"
    let displayName = "Inspection Test"
    let contentTypes: [UTType] = []
    let fileExtensions: [String] = []
    let highlightRules: [HighlightRule] = []
    func makePreviewRenderer() -> (any PreviewRenderer)? { nil }
}
private struct InspectionTestProvider: EditorLanguageProvider {
    let session: InspectionTestSession
    let supportsSyntaxInspection = true
    let documentFormat: any DocumentFormat = InspectionTestFormat()
    let descriptor = LanguageProviderDescriptor(id: "inspection-test", displayName: "Inspection Test",
        fileExtensions: [], distribution: .hostDefined, capabilities: [.diagnostics])
    func makeToolingSession() -> any LanguageToolingSession { session }
}
private actor InspectionTestSession: LanguageToolingSession, ParseSyntaxInspectionSession {
    private(set) var analysisCount = 0
    private(set) var inspectionCount = 0
    private var snapshot: SourceSnapshot?
    private let hold: Bool
    private var started: CheckedContinuation<Void, Never>?
    private var waiting: CheckedContinuation<Void, Never>?
    init(hold: Bool = false) { self.hold = hold }
    func analyze(_ snapshot: SourceSnapshot, change: SourceChange?) async throws -> LanguageProviderAnalysis {
        analysisCount += 1
        self.snapshot = snapshot
        return .init(languageID: "inspection-test", revision: snapshot.revision, tokens: [])
    }
    func waitForInspection() async {
        if inspectionCount == 0 { await withCheckedContinuation { started = $0 } }
    }
    func release() { waiting?.resume(); waiting = nil }
    func inspectSyntax() async throws -> ParseSyntaxInspection? {
        guard let snapshot else { throw LanguageToolingError.documentNotAnalyzed }
        inspectionCount += 1
        if hold {
            started?.resume(); started = nil
            await withCheckedContinuation { waiting = $0 }
        }
        let forest = ParseForestSnapshot(nodes: [
            .init(id: "root", kind: .symbol, label: "fixture", leftExtent: 0, rightExtent: 1)
        ], edges: [], roots: ["root"], ambiguityNodes: [])
        let map = try ParseRecoverySourceMap(originalTokenRanges: [.init(0, snapshot.text.utf16.count)],
            endOfInputOffset: snapshot.text.utf16.count)
        return .init(forest: forest, sourceMap: map, revision: snapshot.revision, coverage: .complete)
    }
}
