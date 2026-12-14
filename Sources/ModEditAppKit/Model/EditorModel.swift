import ModEditCore
import OrgLanguage
import AsciiDocLanguage
import MarkdownLanguageTooling
import LaTeXLanguage
import AppKit
import Combine
import Foundation
import PL0Language
import IncrementalParsing
import LanguageTooling
import Parser

/// Main-actor view model for one editor window.
///
/// Publishes a cheap revision counter instead of a complete `String` on every
/// keystroke. Preview and saving request a snapshot only after their debounce
/// or when the document is written.
@MainActor
final class EditorModel: ObservableObject {
    @Published private(set) var textRevision: UInt64
    @Published private(set) var format: any DocumentFormat
    @Published private(set) var cursorLine = 1
    @Published private(set) var cursorColumn = 1
    @Published private(set) var isDocumentDirty: Bool
    @Published private(set) var lineCount: Int
    /// Revision-bound PL/0 problems and recovery markers drawn over the editor.
    // Feedback is per command so an empty completion and a failed definition
    // lookup cannot overwrite one another's popover message.
    @Published private(set) var languageQueryFeedback: [EditorLanguageService.Kind: String] = [:]
    @Published private(set) var syntaxInspection: ParseSyntaxInspection?
    @Published private(set) var syntaxInspectionFailure: String?
    private var syntaxSession: (any ParseSyntaxInspectionSession)?
    @Published private(set) var pl0Visualization: PL0EditorVisualization?
    /// Monotonic request used to reveal workbench items in the source editor.
    @Published private(set) var revealRequest: EditorRevealRequest?
    /// Latest caret position the live preview should follow.
    @Published private(set) var previewScrollRequest: PreviewScrollRequest?
    /// Latest preview scroll the source editor should reveal without moving
    /// the caret.
    @Published private(set) var editorScrollRequest: EditorScrollRequest?
    @Published private(set) var sourceReplacementRequest: EditorSourceReplacementRequest?
    /// Whether the live-preview pane is shown. Owned here rather than in the
    /// view so the window's toolbar can toggle it.
    @Published var showPreview = true
    /// Directory used to resolve relative image destinations in rendered
    /// Markdown and relative resources in the live preview. The document shell
    /// updates it when the file is saved as, and the preview reloads with the
    /// new base URL.
    @Published var resourceBaseURL: URL?
    /// Whether Markdown syntax outside the caret line is collapsed in the
    /// editor. Only formats that support rendered editing honour this.
    @Published var showsRenderedEditing = false {
        didSet { foldedSourceRanges = [] }
    }
    /// Whether the experimental parser inspector is visible for PL/0.
    let projectionInspection = ProjectionInspection()
    // LaTeX section navigation needs the same cached projection even when
    // the optional Inspector is closed. The existing size limit still applies.
    var inspectsProjection: Bool { (showWorkbench || format.id == "latex") && supportsRenderedEditing && canUseRenderedEditing }
    var visibleSourceOffset: Int { projectionInspection.visibleSourceOffset }

    func updateVisibleSourceOffset(_ offset: Int) {
        let clamped = min(max(0, offset), document.textLength)
        projectionInspection.updateVisibleSourceOffset(clamped)
    }
    @Published var showWorkbench = false {
        didSet { if !inspectsProjection { projectionInspection.clear() } }
    }
    /// Optional window benchmark observer for revision updates in the visible pane.
    var didPresentProblems: ((UInt64) -> Void)?
    @Published var showProblems = false
    @Published private(set) var buildResult: EditorBuildResult?
    @Published private(set) var isBuilding = false
    private var buildID: UUID?
    @Published private(set) var isFormattingDocument = false
    @Published private(set) var languageAnalysisFailure: String?
    @Published private(set) var languageAnalysis: LanguageProviderAnalysis?
    private var toolingDocument: LanguageToolingDocument?
    var documentURL: URL? {
        didSet {
            guard oldValue != documentURL else { return }
            latestProjectAnalysis = nil
            projectFiles.invalidate()
            if documentURL == nil { stopProjectUpdates() }
            else { scheduleProjectRefresh() }
        }
    }
    var revealProjectTarget: ((LaTeXProjectNavigation.Target) async -> Bool)?
    private let latexProject = LaTeXProjectSession()
    private var projectRequest: UInt64 = 0
    private var projectClosed = false
    private var projectUpdating = false
    private var projectRefreshPending = false
    private var projectRefreshTask: Task<Void, Never>?
    private var projectObservers: Set<AnyCancellable> = []
    private(set) var latestProjectAnalysis: LaTeXProjectSession.Analysis?
    private lazy var projectFiles = ProjectFileChangeFeed { [weak self] in
        Task { @MainActor [weak self] in self?.scheduleProjectRefresh() }
    }

    /// Events coalesce independently of the editor's typing debounce. An event
    /// during an update schedules another pass rather than cancelling its reads.
    private func scheduleProjectRefresh() {
        guard !projectClosed, format.id == "latex", documentURL != nil else { return }
        if projectUpdating { projectRefreshPending = true; return }
        guard projectRefreshTask == nil else { return }
        projectRefreshTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            guard let self else { return }
            self.projectRefreshTask = nil
            await self.refreshLanguageDiagnostics()
        }
    }

    func stopProjectUpdates(closing: Bool = false) {
        projectClosed = closing
        projectRequest &+= 1
        projectRefreshTask?.cancel()
        projectRefreshTask = nil
        projectFiles.invalidate()
        projectFiles.stop()
    }

    private func latexOverlays() -> [URL: String] {
        var sources: [URL: String] = [:]
        for document in NSDocumentController.shared.documents.compactMap({ $0 as? ModEditDocument }) {
            if let url = document.fileURL {
                sources[url.standardizedFileURL.resolvingSymlinksInPath()] = document.buffer.content.text
            }
        }
        return sources
    }

    private func refreshLaTeXProject(source: String, revision: UInt64) async -> LaTeXProjectSession.Analysis? {
        guard !projectClosed, format.id == "latex", let documentURL else { return nil }
        // Commands and the typing task may overlap an event-driven refresh.
        // Wait for its transaction instead of returning an older analysis.
        while projectUpdating {
            do { try await Task.sleep(for: .milliseconds(10)) } catch { return nil }
            guard !projectClosed, format.id == "latex", self.documentURL == documentURL,
                  revision == textRevision else { return nil }
        }
        projectUpdating = true
        defer {
            projectUpdating = false
            if projectRefreshPending {
                projectRefreshPending = false
                scheduleProjectRefresh()
            }
        }
        let root = documentURL.standardizedFileURL.resolvingSymlinksInPath()
        let overlays = latexOverlays()
        projectRequest &+= 1
        let request = projectRequest
        func isCurrent(files: Set<URL> = []) -> Bool {
            let relevant = Set(files.map { $0.standardizedFileURL.resolvingSymlinksInPath() })
            func relevantOverlays(_ values: [URL: String]) -> [URL: String] {
                values.filter { relevant.contains($0.key.standardizedFileURL.resolvingSymlinksInPath()) }
            }
            return request == projectRequest && revision == textRevision &&
                self.documentURL == documentURL && documentURL.standardizedFileURL.resolvingSymlinksInPath() == root &&
                format.id == "latex" &&
                !projectClosed && !Task.isCancelled &&
                (files.isEmpty || relevantOverlays(overlays) == relevantOverlays(latexOverlays()))
        }
        let roots: Set<URL> = [root, documentURL.standardizedFileURL]
        let tracked = latestProjectAnalysis?.trackedFiles ?? roots
        await projectFiles.watch(tracked.union(roots))
        // Coverage changes and events racing a read require another pass. Bound
        // retries so a constantly changing project never monopolizes the editor.
        var changes = await projectFiles.takeChanges()
        for _ in 0..<4 {
            guard isCurrent() else { projectFiles.invalidate(); return nil }
            guard let result = try? await latexProject.analyze(
                root: root, source: source, overlays: overlays, changedFiles: changes,
                load: { try? String(contentsOf: $0, encoding: .utf8) }
            ) else { projectFiles.invalidate(); return nil }
            guard isCurrent(files: result.trackedFiles) else {
                projectFiles.invalidate(); projectRefreshPending = true; return nil
            }
            await projectFiles.watch(result.trackedFiles.union(roots))
            let raced = await projectFiles.takeChanges()
            guard isCurrent(files: result.trackedFiles) else {
                projectFiles.invalidate(); projectRefreshPending = true; return nil
            }
            let watching = await projectFiles.isWatching()
            guard isCurrent(files: result.trackedFiles) else {
                projectFiles.invalidate(); projectRefreshPending = true; return nil
            }
            if (raced?.isEmpty == true) || !watching {
                latestProjectAnalysis = result
                if !watching, projectRefreshTask == nil {
                    // Watcher creation can fail (for example an unavailable
                    // volume). Keep useful conservative analysis and retry later.
                    projectRefreshTask = Task { @MainActor [weak self] in
                        do { try await Task.sleep(for: .seconds(1)) } catch { return }
                        guard let self else { return }
                        self.projectRefreshTask = nil
                        self.scheduleProjectRefresh()
                    }
                }
                return result
            }
            // Preserve the complete race batch for the retry. Only a gap or
            // coverage transition needs nil/full reads; an ordinary file event
            // still invalidates just its owner.
            changes = raced
        }
        projectFiles.invalidate()
        projectRefreshPending = true
        return nil
    }

    private let toolingURI = "modedit://current-document"
    @Published private(set) var foldedSourceRanges: [NSRange] = []
    var supportsSyntaxEditing: Bool { ["pl0", "latex"].contains(format.id) && !isRenderedEditingActive }

    func expandSyntaxSelection() {
        guard supportsSyntaxEditing,
              let range = EditorSyntaxRanges(source: textSnapshot(), format: format.id).expanded(selection) else { return }
        foldedSourceRanges.removeAll { NSIntersectionRange($0, range).length > 0 }
        revealSourceRange(.init(location: range.location, length: range.length))
    }

    func foldSyntax() {
        guard supportsSyntaxEditing,
              let range = EditorSyntaxRanges(source: textSnapshot(), format: format.id).fold(at: selection) else { return }
        foldedSourceRanges.removeAll { NSIntersectionRange($0, range).length > 0 }
        foldedSourceRanges.append(range)
        revealSourceRange(.init(location: max(0, range.location - 1), length: 0))
    }

    func unfoldAllSyntax() { foldedSourceRanges = [] }

    @Published private(set) var selection = NSRange(location: 0, length: 0)
    /// The last replacement, used by incremental language services. It is not
    /// published separately because every edit also publishes `textRevision`.
    private(set) var lastSourceEdit: PL0Language.SourceEdit?
    private var nextRevealID: UInt64 = 0
    private var nextPreviewScrollID: UInt64 = 0
    private var nextEditorScrollID: UInt64 = 0
    private var nextReplacementID: UInt64 = 0

    let grammarExamples = GrammarExamplesProject()

    let tabSize = 4
    /// The format catalogue shown in the status-bar picker.
    let registry: FormatRegistry
    /// App-wide appearance, font and wrapping preferences.
    let preferences: EditorPreferences

    /// Called after an edit has been applied to the buffer. The `NSDocument`
    /// shell uses this to record a change for autosave and the window's edited
    /// indicator.
    var onTextChange: (() -> Void)?
    /// Called when the user picks a different format.
    var onFormatChange: ((any DocumentFormat) -> Void)?

    private let document: EditorDocument

    init(document: EditorDocument,
         registry: FormatRegistry? = nil,
         preferences: EditorPreferences = EditorPreferences()) {
        self.document = document
        self.registry = registry ?? document.registry
        self.preferences = preferences
        self.textRevision = document.textGeneration
        self.format = document.currentFormat
        self.isDocumentDirty = document.isDirty
        self.lineCount = document.numberOfLines
        self.lastSourceEdit = nil
        self.pl0Visualization = nil
        self.revealRequest = nil
        self.previewScrollRequest = nil
        self.editorScrollRequest = nil
        self.sourceReplacementRequest = nil
        NotificationCenter.default.publisher(for: .projectOverlayChanged)
            .sink { [weak self] notification in
                let changedURL = notification.object as? URL
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let changedURL, let project = self.latestProjectAnalysis {
                        let url = changedURL.standardizedFileURL
                        guard project.trackedFiles.contains(url) ||
                            project.trackedFiles.contains(url.resolvingSymlinksInPath()) else { return }
                    }
                    self.scheduleProjectRefresh()
                }
            }.store(in: &projectObservers)
        // A suspended app may have missed delivery or volume changes. Activation
        // deliberately sacrifices one selective pass to re-establish certainty.
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.projectFiles.invalidate(restarting: true)
                    self?.scheduleProjectRefresh()
                }
            }.store(in: &projectObservers)
        document.setSaveObserver { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshDocumentState()
            }
        }
        document.setExternalChangeObserver { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAfterExternalChange()
            }
        }
    }

    deinit {
        projectRefreshTask?.cancel()
        document.setSaveObserver(nil)
        document.setExternalChangeObserver(nil)
    }

    func textSnapshot() -> String { document.text }

    /// Whether the current format has an HTML preview small enough to export.
    ///
    /// The size check uses the UTF-16 length only, so menu validation does not
    /// copy the document.
    var canExportPreview: Bool {
        format.makePreviewRenderer() != nil
            && document.textLength <= PreviewLimits.maximumSourceLength
    }

    /// Snapshot for the live preview. Large documents return `nil` instead of
    /// being copied and rendered on every debounce.
    func previewSnapshot(upTo limit: Int) -> String? {
        document.textSnapshot(upTo: limit)
    }

    var documentTextGeneration: UInt64 { document.textGeneration }

    /// Applies one TextKit edit using UTF-16 offsets. `editedRange` is the
    /// post-edit range and `delta` is the change in storage length.
    @discardableResult
    func applyTextEdit(editedRange: NSRange, delta: Int, replacement: String) -> UInt64 {
        foldedSourceRanges = []
        let oldLength = editedRange.length - delta
        let oldRange = NSRange(location: editedRange.location, length: oldLength)
        let baseVersion = document.textGeneration
        let generation = document.replaceText(in: oldRange, with: replacement)
        lastSourceEdit = PL0Language.SourceEdit(
            baseVersion: baseVersion,
            replacedRange: SourceRange(location: oldRange.location, length: oldRange.length),
            replacementLength: (replacement as NSString).length)
        pl0Visualization = nil
        languageAnalysis = nil
        syntaxInspection = nil
        syntaxInspectionFailure = nil
        languageAnalysisFailure = nil
        languageQueryFeedback = [:]
        clearBuild()
        textRevision = generation
        lineCount = document.numberOfLines
        isDocumentDirty = document.isDirty
        onTextChange?()
        NotificationCenter.default.post(name: .projectOverlayChanged, object: documentURL)
        return generation
    }

    func updateCursor(line: Int, column: Int, selection: NSRange) {
        if self.selection != selection { self.selection = selection }
        foldedSourceRanges.removeAll { NSLocationInRange(selection.location, $0) }
        let line = max(1, line)
        let column = max(1, column)
        if cursorLine != line {
            cursorLine = line
            requestPreviewScroll(toLine: line)
        }
        if cursorColumn != column { cursorColumn = column }
    }

    /// Publishes a new request even when the line is unchanged, so a fresh
    /// preview pane (or one that was manually scrolled away) follows the
    /// caret again.
    func requestPreviewScroll(toLine line: Int) {
        let line = max(1, min(line, lineCount))
        nextPreviewScrollID &+= 1
        previewScrollRequest = PreviewScrollRequest(id: nextPreviewScrollID, line: line)
    }

    /// Scrolls the editor without changing the caret, in response to the user
    /// browsing the preview.
    func scrollEditor(toPreviewLine line: Int) {
        let line = max(1, min(line, lineCount))
        nextEditorScrollID &+= 1
        editorScrollRequest = EditorScrollRequest(id: nextEditorScrollID, line: line)
    }

    func acknowledgeEditorScrollRequest(id: UInt64) {
        if editorScrollRequest?.id == id { editorScrollRequest = nil }
    }

    /// Shared line lookup used by the status bar and the gutter.
    func lineAndColumn(at location: Int) -> (line: Int, column: Int) {
        document.lineAndColumn(at: location)
    }

    func diagnosticExcerpt(in range: SourceRange) -> DiagnosticSourceExcerpt {
        document.diagnosticExcerpt(in: NSRange(location: range.location, length: range.length), tabWidth: tabSize)
    }

    /// UTF-16 offset of a one-based line start, clamped to the document.
    func lineStart(atLine line: Int) -> Int {
        document.lineStart(atLine: line)
    }

    /// Refreshes UI state after a document replacement that did not originate
    /// in the text view (for example Revert to Saved).
    func refreshAfterExternalChange() {
        NotificationCenter.default.post(name: .projectOverlayChanged, object: documentURL)
        foldedSourceRanges = []
        lastSourceEdit = nil
        pl0Visualization = nil
        languageAnalysis = nil
        syntaxInspection = nil
        syntaxInspectionFailure = nil
        languageAnalysisFailure = nil
        languageQueryFeedback = [:]
        clearBuild()
        toolingDocument = nil
        syntaxSession = nil
        let wasLaTeX = format.id == "latex"
        format = document.currentFormat
        if wasLaTeX, format.id != "latex" {
            stopProjectUpdates()
            latestProjectAnalysis = nil
        }
        textRevision = document.textGeneration
        lineCount = document.numberOfLines
        isDocumentDirty = document.isDirty
    }

    private func refreshDocumentState() {
        isDocumentDirty = document.isDirty
    }

    /// Switches the document's format (highlighting and preview).
    func setFormat(_ newFormat: any DocumentFormat) {
        foldedSourceRanges = []
        projectionInspection.clear()
        stopProjectUpdates()
        latestProjectAnalysis = nil
        format = newFormat
        if !newFormat.supportsRenderedEditing {
            showsRenderedEditing = false
        }
        pl0Visualization = nil
        languageAnalysis = nil
        syntaxInspection = nil
        syntaxInspectionFailure = nil
        languageAnalysisFailure = nil
        languageQueryFeedback = [:]
        clearBuild()
        toolingDocument = nil
        syntaxSession = nil
        document.setFormat(newFormat)
        onFormatChange?(newFormat)
        requestPreviewScroll(toLine: cursorLine)
    }

    var supportsRenderedEditing: Bool { format.supportsRenderedEditing }

    /// Rendered editing parses the document on each edit, so very large files
    /// stay in source mode. The limit matches the scale where live preview
    /// remains comfortable; it can be raised once incremental parsing work is
    /// shared with the preview.
    static let maximumRenderedEditingLength = 512 * 1_024

    var canUseRenderedEditing: Bool {
        format.supportsRenderedEditing
            && (format.id == "markdown" || document.textLength <= Self.maximumRenderedEditingLength)
    }

    /// Rendered editing only takes effect for formats that opt in and
    /// documents small enough to project on each edit.
    var isRenderedEditingActive: Bool {
        showsRenderedEditing && canUseRenderedEditing
    }

    func toggleRenderedEditing() {
        guard canUseRenderedEditing else { return }
        showsRenderedEditing.toggle()
    }

    var supportsSyntaxInspection: Bool { registry.provider(withID: format.id)?.supportsSyntaxInspection == true }
    var supportsInspector: Bool { format.id == "pl0" || supportsRenderedEditing || supportsSyntaxInspection }

    /// Inspection is a view action, never a language selection. In particular,
    /// Pascal source must not be handed to PL/0 merely to open its CST pane.
    func toggleInspector() {
        guard supportsInspector else { return }
        showWorkbench.toggle()
    }

    /// Accepts only current PL/0 results. This is the final stale-result guard
    /// between the detached parser and TextKit presentation.
    func publishPL0Visualization(_ result: PL0Language.ParseResult) {
        guard format.id == "pl0", result.version == textRevision else { return }
        pl0Visualization = PL0EditorVisualization(result: result)
    }

    var supportsCompletion: Bool { registry.provider(withID: format.id)?.supportsCompletion == true }
    var supportsDefinition: Bool { registry.provider(withID: format.id)?.supportsDefinition == true }

    var supportsProblems: Bool {
        registry.provider(withID: format.id)?.descriptor.capabilities.contains(.diagnostics) == true
    }

    var canFormatDocument: Bool {
        !isFormattingDocument
            && registry.provider(withID: format.id)?.descriptor.capabilities.contains(.formatting) == true
    }

    func formatDocument() async throws {
        guard canFormatDocument, let provider = registry.provider(withID: format.id) else { return }
        let snapshot = IncrementalParsing.SourceSnapshot(
            text: textSnapshot(), revision: .init(documentTextGeneration))
        isFormattingDocument = true
        defer { isFormattingDocument = false }
        let result: Result<String, any Error>
        do {
            result = .success(try await provider.makeToolingSession().format(snapshot))
        } catch {
            result = .failure(error)
        }
        guard format.id == provider.descriptor.id,
              snapshot.revision.rawValue == textRevision,
              snapshot.revision.rawValue == documentTextGeneration else { return }
        requestSourceReplacement(try result.get())
    }

    var problemsStatusTitle: String {
        if languageAnalysisFailure != nil { return "Check failed" }
        guard languageAnalysis != nil || buildResult != nil else { return "Problems" }
        return "\(problemCount) \(problemCount == 1 ? "problem" : "problems")"
    }

    var problemCount: Int {
        (languageAnalysis?.diagnostics.count ?? 0) + (buildResult?.diagnostics.count ?? 0)
    }

    func buildPL0() async {
        guard format.id == "pl0", !isBuilding else { return }
        let id = UUID()
        let snapshot = PL0Language.SourceSnapshot(version: textRevision, text: textSnapshot())
        buildID = id
        buildResult = nil
        isBuilding = true
        let result = await Task.detached(priority: .userInitiated) {
            EditorBuildResult.compile(snapshot)
        }.value
        guard buildID == id else { return }
        isBuilding = false
        buildID = nil
        guard snapshot.version == documentTextGeneration else { return }
        buildResult = result
    }

    private func clearBuild() {
        buildID = nil
        buildResult = nil
        isBuilding = false
    }

    func refreshLanguageDiagnostics() async {
        guard let provider = registry.provider(withID: format.id),
              provider.descriptor.capabilities.contains(.diagnostics) else { return }
        languageAnalysisFailure = nil
        let snapshot = IncrementalParsing.SourceSnapshot(
            text: textSnapshot(), revision: .init(textRevision))
        let session: LanguageToolingDocument
        if let existing = toolingDocument { session = existing }
        else {
            let live = provider.makeToolingSession(documentURI: toolingURI)
            syntaxSession = live as? any ParseSyntaxInspectionSession
            session = LanguageToolingDocument(provider: EditorSessionProvider(
                descriptor: provider.descriptor, session: live), documentURI: toolingURI)
            toolingDocument = session
        }
        while isCurrent(session, revision: snapshot.revision.rawValue), !Task.isCancelled {
            do {
                var result: LanguageProviderAnalysis
                let previous = await session.snapshot
                if previous == snapshot, let cached = await session.analysis {
                    result = cached
                } else {
                    result = try await session.update(
                        snapshot, change: exactChange(from: previous, to: snapshot))
                }
                if format.id == "latex", let url = documentURL?.standardizedFileURL.resolvingSymlinksInPath() {
                    guard let project = await refreshLaTeXProject(source: snapshot.text, revision: snapshot.revision.rawValue)
                        else { return }
                    result = .init(languageID: result.languageID, revision: result.revision,
                        artifact: result.artifact, tokens: result.tokens,
                        diagnostics: result.diagnostics.filter { !$0.id.hasPrefix("latex.binding.") }
                            + (project.diagnostics[url] ?? []),
                        recoveryEdits: result.recoveryEdits, embeddedRegions: result.embeddedRegions,
                        operations: result.operations)
                }
                guard isCurrent(session, revision: result.revision.rawValue),
                      !Task.isCancelled else { return }
                languageAnalysis = result
                pl0Visualization = PL0EditorVisualization(analysis: result,
                    insertionReplacements: suggestedReplacements)
                if showWorkbench { await refreshSyntaxInspection() }
                return
            } catch LanguageToolingError.documentUpdateInProgress {
                do { try await Task.sleep(for: .milliseconds(15)) } catch { return }
            } catch {
                guard isCurrent(session, revision: snapshot.revision.rawValue), !Task.isCancelled else { return }
                languageAnalysisFailure = "Could not check the source. Try again."
                return
            }
        }
    }

    /// Inspection is optional and revision-checked separately from diagnostics.
    /// A late reply must not restore a tree cleared by an edit or language change.
    func refreshSyntaxInspection() async {
        guard showWorkbench, supportsSyntaxInspection, let syntaxSession,
              let document = toolingDocument, let analysis = languageAnalysis,
              analysis.revision.rawValue == textRevision else { return }
        let revision = textRevision
        do {
            let result = try await syntaxSession.inspectSyntax()
            guard isCurrent(document, revision: revision) else { return }
            if let result, result.revision.rawValue != revision { return }
            syntaxInspection = result
            syntaxInspectionFailure = nil
        } catch {
            guard isCurrent(document, revision: revision) else { return }
            syntaxInspection = nil
            syntaxInspectionFailure = "Syntax inspection could not finish. Problems and editing remain available."
        }
    }

    func revealSyntax(_ range: IncrementalParsing.SourceRange, revision: SourceRevision) {
        guard supportsSyntaxInspection, revision.rawValue == textRevision,
              let view = syntaxInspection, view.revision == revision,
              view.rows.contains(where: { $0.range == range }) || view.deletedRanges.contains(range) else { return }
        revealSourceRange(range)
    }

    private func exactChange(
        from previous: IncrementalParsing.SourceSnapshot?,
        to snapshot: IncrementalParsing.SourceSnapshot
    ) -> SourceChange? {
        guard let previous, let edit = lastSourceEdit,
              edit.baseVersion == previous.revision.rawValue,
              snapshot.revision.rawValue == previous.revision.rawValue + 1 else {
            return try? EditorSourceTransition.change(from: previous, to: snapshot)
        }
        let newRange = NSRange(location: edit.replacedRange.location, length: edit.replacementLength)
        guard let range = Range(newRange, in: snapshot.text) else { return nil }
        let change = try? IncrementalParsing.SourceEdit(
            baseRevision: previous.revision, range: edit.replacedRange,
            replacement: String(snapshot.text[range])).applying(to: previous)
        return change?.after == snapshot ? change : nil
    }

    private func isCurrent(_ session: LanguageToolingDocument, revision: UInt64) -> Bool {
        toolingDocument === session && textRevision == revision && documentTextGeneration == revision
    }

    func goToDefinition() async -> Bool {
        languageQueryFeedback[.definition] = nil
        guard supportsDefinition else {
            languageQueryFeedback[.definition] = languageService(.definition).explanation
            return false
        }
        let revision = textRevision
        let selected = selection
        if format.id == "latex", let documentURL, let revealProjectTarget {
            let project = await refreshLaTeXProject(source: textSnapshot(), revision: revision)
            let target = project?.definition(in: documentURL.standardizedFileURL.resolvingSymlinksInPath(),
                                             at: selected.location)
            guard format.id == "latex", revision == textRevision, selected == selection else { return false }
            guard project != nil else {
                languageQueryFeedback[.definition] = "The project could not be checked. Try again."
                return false
            }
            guard let target else {
                languageQueryFeedback[.definition] = "No definition at this position."
                return false
            }
            let opened = await revealProjectTarget(target)
            if !opened, format.id == "latex", revision == textRevision {
                languageQueryFeedback[.definition] = "The definition target could not be opened."
            }
            return opened
        }
        await refreshLanguageDiagnostics()
        guard let session = toolingDocument, isCurrent(session, revision: revision),
              selection == selected else { return false }
        // A failed update must not let queries use the session's older snapshot.
        guard languageAnalysis?.revision.rawValue == revision else {
            languageQueryFeedback[.definition] = languageAnalysisFailure ?? "Language analysis is not ready. Try again."
            return false
        }
        let map = SourceLineMap(textSnapshot())
        let location: ToolingLocation?
        do { location = try await session.definition(at: map.position(of: selected.location)) }
        catch {
            guard isCurrent(session, revision: revision), selection == selected else { return false }
            languageQueryFeedback[.definition] = "Definition lookup could not finish. Try again."
            return false
        }
        guard isCurrent(session, revision: revision), selection == selected else { return false }
        guard let location else {
            languageQueryFeedback[.definition] = "No definition at this position."
            return false
        }
        guard location.uri == toolingURI, let range = map.sourceRange(location.range) else {
            languageQueryFeedback[.definition] = "The definition target cannot be opened in this document."
            return false
        }
        revealSourceRange(range)
        return true
    }

    func completionSuggestions() async -> [EditorCompletionSuggestion] {
        languageQueryFeedback[.completion] = nil
        guard supportsCompletion else {
            languageQueryFeedback[.completion] = languageService(.completion).explanation
            return []
        }
        let revision = textRevision
        let selected = selection
        let source = textSnapshot() as NSString
        guard selected.location <= source.length else { return [] }
        let prefixRange = selected.length == 0
            ? (source.substring(to: selected.location) as NSString).range(
                of: "[a-zA-Z_][a-zA-Z_0-9]*$", options: .regularExpression)
            : selected
        let replacementRange = prefixRange.location == NSNotFound ? selected : prefixRange
        let prefix = selected.length == 0 ? source.substring(with: replacementRange) : ""
        await refreshLanguageDiagnostics()
        guard let session = toolingDocument, isCurrent(session, revision: revision),
              selection == selected else { return [] }
        guard languageAnalysis?.revision.rawValue == revision else {
            languageQueryFeedback[.completion] = languageAnalysisFailure ?? "Language analysis is not ready. Try again."
            return []
        }
        let position = SourceLineMap(source as String).position(of: selected.location)
        let items: [ToolingCompletionItem]
        do { items = try await session.completions(at: position) }
        catch {
            guard isCurrent(session, revision: revision), selection == selected else { return [] }
            languageQueryFeedback[.completion] = "Completion could not finish. Try again."
            return []
        }
        guard isCurrent(session, revision: revision), selection == selected else { return [] }
        let map = SourceLineMap(source as String)
        let suggestions: [EditorCompletionSuggestion] = items.compactMap { item -> EditorCompletionSuggestion? in
            if let explicit = item.replacementRange {
                // A language-owned key/control word can include spaces or a
                // backslash. Its replacement and filtering must not be reduced
                // to the editor's generic ASCII word prefix.
                guard let range = map.sourceRange(explicit),
                      range.location <= selected.location,
                      NSMaxRange(selected) <= range.upperBound else { return nil }
                return .init(item: item, revision: revision, selection: selected,
                             range: NSRange(location: range.location, length: range.length))
            }
            guard item.label.lowercased().hasPrefix(prefix.lowercased()) else { return nil }
            return .init(item: item, revision: revision, selection: selected, range: replacementRange)
        }
        if suggestions.isEmpty { languageQueryFeedback[.completion] = "No completions at this position." }
        return suggestions
    }

    func acceptCompletion(_ suggestion: EditorCompletionSuggestion) {
        guard selection == suggestion.selection else { return }
        requestLanguageEdit(suggestion.item.insertText, range: suggestion.range,
                            revision: suggestion.revision)
    }

    func suggestedReplacement(for action: LanguageProviderRecoveryAction) -> String? {
        switch action {
        case .insert(let terminal, _):
            if format.id == "latex" { return LaTeXRecoveryTooling.recoveryReplacement(for: action) }
            if format.id == "bibtex" { return terminal }
            if format.id == "org" { return OrgProvider.recoveryReplacement(for: action) }
            if format.id == "asciidoc" { return AsciiDocProvider.recoveryReplacement(for: action) }
            if format.id == "markdown" { return MarkdownProvider.recoveryReplacement(for: action) }
            if format.id == "pl0" { return PL0Provider.recoveryReplacement(for: action) }
            let literal = terminal.hasPrefix("'") && terminal.hasSuffix("'")
                ? String(terminal.dropFirst().dropLast()) : terminal
            // Provider terminal names can describe categories, such as identifier.
            return [".", ";", ",", ":", ")", "]", "}", ":="].contains(literal) ? literal : nil
        case .delete: return ""
        case .replace(_, _, let replacement): return replacement
        case .skip: return nil
        }
    }

    /// The JSON and BibTeX parsers unwind from the innermost container outwards at EOF.
    /// Its recovery list therefore already gives the insertion order. A comma
    /// at that offset cannot separate two values. Keep the provider diagnostics
    /// intact and combine only unambiguous, co-located punctuation repairs.
    var suggestedReplacements: [LanguageProviderRecoveryEdit: String] {
        guard let analysis = languageAnalysis else { return [:] }
        var replacements: [LanguageProviderRecoveryEdit: String] = [:]
        var closers: [LanguageProviderRecoveryEdit] = []
        var canCombine = true
        let end = document.textLength
        for fix in analysis.recoveryEdits where fix.diagnosticID != nil {
            if ["json", "bibtex"].contains(format.id), case .insert(let terminal, let offset) = fix.action, offset == end {
                switch terminal {
                case ",": continue
                case "]", "}", ")", "\"": closers.append(fix)
                default: canCombine = false
                }
            }
            replacements[fix] = suggestedReplacement(for: fix.action)
        }
        if canCombine, closers.count > 1, let first = closers.first {
            // Identical nested arrays can emit equal edits. Collect their text
            // before removing duplicates from the display lookup.
            let text = closers.compactMap { replacements[$0] }.joined()
            for fix in closers { replacements.removeValue(forKey: fix) }
            replacements[first] = text
        }
        return replacements
    }

    func applySuggestedFix(_ fix: LanguageProviderRecoveryEdit, revision: UInt64) {
        guard let analysis = languageAnalysis, analysis.revision.rawValue == revision,
              analysis.recoveryEdits.contains(fix),
              fix.diagnosticID != nil,
              let replacement = suggestedReplacements[fix] else { return }
        let range = fix.action.range
        requestLanguageEdit(replacement, range: NSRange(location: range.location, length: range.length),
                            revision: revision)
    }

    private func requestLanguageEdit(_ text: String, range: NSRange, revision: UInt64) {
        guard revision == textRevision, revision == documentTextGeneration,
              Range(range, in: textSnapshot()) != nil else { return }
        nextReplacementID &+= 1
        sourceReplacementRequest = EditorSourceReplacementRequest(
            id: nextReplacementID, text: text,
            range: .init(location: range.location, length: range.length), revision: revision)
    }

    func revealLaTeXSection(_ section: LaTeXSection, revision: UInt64) {
        // TextKit can be a revision ahead of the visible inspector during typing.
        guard format.id == "latex", revision == textRevision,
              revision == documentTextGeneration else { return }
        revealSourceRange(.init(location: section.range.lowerBound, length: section.range.count))
    }

    func revealSourceRange(_ range: SourceRange) {
        nextRevealID &+= 1
        revealRequest = EditorRevealRequest(id: nextRevealID, range: range)
    }

    func acknowledgeRevealRequest(id: UInt64) {
        if revealRequest?.id == id { revealRequest = nil }
    }

    func requestSourceReplacement(_ text: String) {
        guard text != textSnapshot() else { return }
        nextReplacementID &+= 1
        sourceReplacementRequest = EditorSourceReplacementRequest(
            id: nextReplacementID, text: text, range: nil, revision: textRevision)
    }

    func acknowledgeSourceReplacement(id: UInt64) {
        if sourceReplacementRequest?.id == id { sourceReplacementRequest = nil }
    }
}

struct EditorCompletionSuggestion: Identifiable {
    let item: ToolingCompletionItem
    let revision: UInt64
    let selection: NSRange
    let range: NSRange
    var id: String { item.id }
}

extension EditorModel: LineNumberSource {
    func lineNumber(at location: Int) -> Int {
        document.lineAndColumn(at: location).line
    }

    func isLineStart(at location: Int) -> Bool {
        document.isLineStart(at: location)
    }
}
