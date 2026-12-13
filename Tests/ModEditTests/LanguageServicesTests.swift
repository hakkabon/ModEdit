import AppKit
import IncrementalParsing
import LanguageTooling
import Testing
import UniformTypeIdentifiers
@testable import ModEditCore
@testable import ModEditAppKit

@MainActor
struct LanguageServicesTests {
    @Test func summaryUsesInstalledNativeCommandGates() throws {
        for provider in FormatRegistry.standard.allProviders {
            let model = EditorModel(document: EditorDocument())
            model.setFormat(provider.documentFormat)
            #expect(!model.languageServiceScope.isEmpty)
            let rows = EditorLanguageService.Kind.allCases.map(model.languageService)
            #expect(Set(rows.map(\.id)).count == rows.count)
            #expect(rows.allSatisfy { !$0.explanation.isEmpty })
            #expect(model.languageService(.completion).enabled == model.supportsCompletion)
            #expect(model.languageService(.definition).enabled == model.supportsDefinition)
            #expect(model.languageService(.formatting).enabled == model.canFormatDocument)
            #expect(model.languageService(.inspector).enabled == model.supportsInspector)
            #expect(model.languageService(.problems).enabled == model.supportsProblems)
            #expect(model.languageService(.preview).enabled == model.format.supportsPreview)
            #expect(model.languageService(.structure).enabled == model.supportsSyntaxEditing)
            #expect(model.languageAnalysis == nil) // Reading capabilities must not analyze source.
        }
    }

    @Test func pascalScopeAndUnavailableActionsHaveConcreteExplanations() {
        let model = EditorModel(document: EditorDocument())
        model.setFormat(PascalFormat())
        #expect(model.languageServiceScope.contains("declarations precede begin"))
        #expect(model.languageServiceScope.contains("not a general type checker"))
        #expect(model.languageService(.completion).enabled)
        #expect(model.languageService(.inspector).supported)
        #expect(model.languageService(.inspector).enabled)
        #expect(!model.languageService(.formatting).supported)
        #expect(!model.languageService(.rename).supported)
    }

    @Test func temporaryRestrictionsRemainDistinctFromUnsupportedServices() {
        let document = EditorDocument()
        document.setText("\\section{A}")
        let model = EditorModel(document: document)
        model.setFormat(LaTeXFormat())
        #expect(model.languageService(.structure).enabled)
        model.toggleRenderedEditing()
        #expect(model.languageService(.structure).supported)
        #expect(!model.languageService(.structure).enabled)
        #expect(model.languageService(.structure).status == "Unavailable now")
        #expect(model.languageService(.structure).explanation.contains("source editing"))
        document.setText(String(repeating: "x", count: EditorModel.maximumRenderedEditingLength + 1))
        #expect(model.languageService(.renderedEditing).supported)
        #expect(!model.languageService(.renderedEditing).enabled)
        #expect(model.languageService(.renderedEditing).explanation.contains("size limit"))
    }

    @Test(arguments: ["pascal", "plaintext"])
    func servicesToolbarIsAlwaysAvailableAndExplainsInspectorAvailability(id: String) throws {
        let model = EditorModel(document: EditorDocument())
        model.setFormat(try #require(model.registry.format(withID: id)))
        let controller = ModEditWindowController(model: model)
        defer { controller.close() }
        let toolbar = try #require(controller.window?.toolbar)
        let servicesID = NSToolbarItem.Identifier("ModEdit.LanguageServices")
        #expect(controller.toolbarDefaultItemIdentifiers(toolbar).contains(servicesID))
        let item = try #require(controller.toolbar(toolbar, itemForItemIdentifier: servicesID, willBeInsertedIntoToolbar: false))
        #expect(item.view != nil)
        #expect(controller.validateToolbarItem(item))
        let inspector = try #require(controller.toolbar(toolbar,
            itemForItemIdentifier: .init("ModEdit.ToggleWorkbench"), willBeInsertedIntoToolbar: false))
        #expect(controller.validateToolbarItem(inspector) == (id == "pascal"))
        #expect(inspector.toolTip == model.languageService(.inspector).explanation)
        let menu = NSMenuItem(title: "Format", action: #selector(ModEditWindowController.formatDocument(_:)), keyEquivalent: "")
        #expect(!controller.validateMenuItem(menu))
        #expect(menu.toolTip == model.languageService(.formatting).explanation)
    }

    @Test func unsupportedEmptyAndFailedQueriesHaveDifferentFeedback() async throws {
        let document = EditorDocument()
        document.setText("var answer; begin zzz := 1 end.")
        let model = EditorModel(document: document)
        model.setFormat(PlainTextFormat())
        #expect(await model.completionSuggestions().isEmpty)
        #expect(model.languageQueryFeedback[.completion]?.contains("no completion") == true)
        model.setFormat(PL0Format())
        model.updateCursor(line: 1, column: 1, selection: NSRange(location: (document.text as NSString).range(of: "zzz").location + 3, length: 0))
        #expect(await model.completionSuggestions().isEmpty)
        #expect(model.languageQueryFeedback[.completion] == "No completions at this position.")
        #expect(await model.goToDefinition() == false)
        #expect(model.languageQueryFeedback[.definition] == "No definition at this position.")
        model.setFormat(PlainTextFormat())
        #expect(model.languageQueryFeedback.isEmpty)

        let session = ServiceFailureSession()
        let failing = makeModel(session)
        #expect(await failing.completionSuggestions().isEmpty)
        #expect(failing.languageQueryFeedback[.completion] == "Completion could not finish. Try again.")
        #expect(await failing.goToDefinition() == false)
        #expect(failing.languageQueryFeedback[.definition] == "Definition lookup could not finish. Try again.")
    }

    @Test func analysisFailureIsVisibleAndRetryClearsIt() async throws {
        let session = ServiceFailureSession(failAnalysis: true)
        let model = makeModel(session)
        await model.refreshLanguageDiagnostics()
        #expect(model.languageAnalysis == nil)
        #expect(model.languageAnalysisFailure == "Could not check the source. Try again.")
        #expect(model.problemsStatusTitle == "Check failed")
        #expect(await model.completionSuggestions().isEmpty)
        #expect(model.languageQueryFeedback[.completion] == model.languageAnalysisFailure)
        await session.allowAnalysis()
        await model.refreshLanguageDiagnostics()
        #expect(model.languageAnalysis != nil)
        #expect(model.languageAnalysisFailure == nil)
        #expect(model.problemsStatusTitle == "0 problems")
    }

    @Test func lateQueryFailureDoesNotRestoreFeedbackAfterAnEdit() async throws {
        let session = ServiceFailureSession(holdCompletion: true)
        let model = makeModel(session)
        let query = Task { await model.completionSuggestions() }
        await session.waitForCompletion()
        model.applyTextEdit(editedRange: NSRange(location: 0, length: 1), delta: 1, replacement: "x")
        await session.releaseCompletion()
        #expect(await query.value.isEmpty)
        #expect(model.languageQueryFeedback.isEmpty)
        #expect(model.languageAnalysis == nil)
        #expect(model.problemsStatusTitle == "Problems")
    }

    private func makeModel(_ session: ServiceFailureSession) -> EditorModel {
        let provider = ServiceFailureProvider(session: session)
        let registry = FormatRegistry(providers: [provider],
            fallbackProvider: BundledFormatLanguageProvider(format: PlainTextFormat()))
        let model = EditorModel(document: EditorDocument(), registry: registry)
        model.setFormat(provider.documentFormat)
        return model
    }
}

private struct ServiceFailureFormat: DocumentFormat {
    let id = "service-test"
    let displayName = "Service Test"
    let contentTypes: [UTType] = []
    let fileExtensions: [String] = []
    let highlightRules: [HighlightRule] = []
    func makePreviewRenderer() -> (any PreviewRenderer)? { nil }
}

private struct ServiceFailureProvider: EditorLanguageProvider {
    let session: ServiceFailureSession
    let documentFormat: any DocumentFormat = ServiceFailureFormat()
    let supportsCompletion = true
    let supportsDefinition = true
    let descriptor = LanguageProviderDescriptor(id: "service-test", displayName: "Service Test",
        fileExtensions: [], distribution: .hostDefined, capabilities: [.diagnostics, .semantics])
    func makeToolingSession() -> any LanguageToolingSession { session }
}

private actor ServiceFailureSession: LanguageToolingSession {
    private var failAnalysis: Bool
    private let holdCompletion: Bool
    private var completionStarted = false
    private var startWaiter: CheckedContinuation<Void, Never>?
    private var completionWaiter: CheckedContinuation<Void, Never>?
    init(failAnalysis: Bool = false, holdCompletion: Bool = false) {
        self.failAnalysis = failAnalysis
        self.holdCompletion = holdCompletion
    }
    func waitForCompletion() async {
        if !completionStarted { await withCheckedContinuation { startWaiter = $0 } }
    }
    func releaseCompletion() { completionWaiter?.resume(); completionWaiter = nil }
    func allowAnalysis() { failAnalysis = false }
    func analyze(_ snapshot: SourceSnapshot, change: SourceChange?) async throws -> LanguageProviderAnalysis {
        if failAnalysis { throw LanguageToolingError.unsupportedOperation("test-analysis") }
        return .init(languageID: "service-test", revision: snapshot.revision, tokens: [])
    }
    func completions(at position: ToolingPosition) async throws -> [ToolingCompletionItem] {
        if holdCompletion {
            completionStarted = true
            startWaiter?.resume(); startWaiter = nil
            await withCheckedContinuation { completionWaiter = $0 }
        }
        throw LanguageToolingError.unsupportedOperation("test-completion")
    }
    func definition(at position: ToolingPosition) async throws -> ToolingLocation? {
        throw LanguageToolingError.unsupportedOperation("test-definition")
    }
}
