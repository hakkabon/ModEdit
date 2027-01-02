import ModEditCore
import DOTLanguage
import IncrementalParsing
import LanguageTooling
import SwiftUI
import UIKit

struct PadEditor: View {
    @Binding var text: String
    let format: PadFormat
    let snapshot: SourceSnapshot
    let currentGeneration: () -> UInt64
    let diagnosticExcerpt: (NSRange, UInt64) -> DiagnosticSourceExcerpt?
    private var generation: UInt64 { snapshot.revision.rawValue }
    let documentName: String
    @StateObject private var services = PadAnalysis()
    @StateObject private var exporter = PadExporter()
    @StateObject private var textActions = PadTextActions()
    @State private var selection = NSRange(location: 0, length: 0)
    @State private var stickyRoutine: PadPascalRoutine?
    @State private var showPreview = true
    @State private var foldedRanges: [NSRange] = []
    @State private var foldGeneration: UInt64?
    @State private var showFoldUnavailable = false
    @State private var showExpansionUnavailable = false
    @State private var showProblems = true
    @State private var activeProblemID: String?
    @State private var lookingUpPascalLocation = false
    @State private var sourceLocations: SourceLocations?
    @State private var syntaxPresentation: PadSyntaxPresentation?
    @State private var showSyntaxTree = false
    @State private var completionResults: CompletionResults?
    @State private var selectedCompletionID: String?
    @State private var completionPageSize = 1
    @ScaledMetric(relativeTo: .body) private var completionRowHeight: CGFloat = 44
    @State private var memberCompletion: MemberCompletion?
    @State private var memberHighlights: [MemberHighlight] = []
    @State private var showDefinitionUnavailable = false
    @State private var symbolInformation: String?
    @State private var showRename = false
    @State private var renameRequest: RenameRequest?
    @State private var proposedName = ""
    @State private var renameFailure: String?
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        editorContent
        .toolbar { editorToolbar }
        .fileExporter(isPresented: $exporter.isPresented,
                      document: exporter.document,
                      contentType: exporter.contentType,
                      defaultFilename: exporter.filename) { result in
            if case .failure(let error) = result {
                exporter.errorMessage = error.localizedDescription
            }
        }
        .alert("Export Failed", isPresented: exportErrorPresented) {
            Button("OK", role: .cancel) { exporter.errorMessage = nil }
        } message: {
            Text(exporter.errorMessage ?? "")
        }
        .alert("No definition found", isPresented: $showDefinitionUnavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Place the caret on a Pascal name declared in this file and try again.")
        }
        .alert("No larger syntax selection", isPresented: $showExpansionUnavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Place the caret inside a Pascal construct to expand its selection.")
        }
        .alert("No fold at this position", isPresented: $showFoldUnavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Place the caret in a complete Pascal construct with a multiline body.")
        }
        .alert("Symbol Information", isPresented: Binding(
            get: { symbolInformation != nil },
            set: { if !$0 { symbolInformation = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(symbolInformation ?? "")
        }
        .alert("Rename Symbol", isPresented: $showRename) {
            TextField("New name", text: $proposedName)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Cancel", role: .cancel) { renameRequest = nil }
            Button("Rename") {
                guard let request = renameRequest else { return }
                let name = proposedName
                renameRequest = nil
                Task { await rename(request, to: name) }
            }.disabled(proposedName.isEmpty)
        }
        .alert("Could not rename symbol", isPresented: Binding(
            get: { renameFailure != nil },
            set: { if !$0 { renameFailure = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(renameFailure ?? "")
        }
        .sheet(item: $sourceLocations) { results in
            sourceLocationsPane(results)
        }
        .sheet(item: $completionResults, onDismiss: restoreCompletionEditorFocus) { results in
            completionsPane(results)
        }
        .onChange(of: generation) { _, _ in
            foldedRanges = []
            stickyRoutine = nil
            activeProblemID = nil
            dismissInvalidMemberCompletion()
        }
        .onChange(of: selection) { _, range in
            dismissInvalidMemberCompletion()
            foldedRanges.removeAll {
                NSLocationInRange(range.location, $0) || NSIntersectionRange(range, $0).length > 0
            }
            if format == .pascal, let id = activeProblemID,
               let problem = services.analysis?.diagnostics.first(where: { $0.id == id }),
               range != NSRange(location: problem.range.location, length: problem.range.length) {
                activeProblemID = nil
            }
        }
        .onChange(of: memberHighlight) { _, highlight in
            guard let highlight else { return }
            // Commit the fallback as well as an explicit selection. If a field
            // drops out, returning it to the list must not steal the highlight.
            selectedCompletionID = highlight.fieldID
            guard highlight.fieldID != nil else { return }
            // Keep recent source and caret positions so the same prefix on
            // two different receivers can remember different selections.
            memberHighlights.append(highlight)
            if memberHighlights.count > 32 { memberHighlights.removeFirst() }
        }
        // Source generations also change for canonically equivalent Unicode
        // spellings, unlike a String task ID. They bind repairs to exact input.
        .task(id: generation) {
            await services.refresh(snapshot.text, format: format, generation: generation)
            await loadMemberCandidates()
        }
    }

    private var editorContent: some View {
        VStack(spacing: 0) {
            // AnyLayout preserves the UITextView (and its undo manager) when
            // a multitasking window changes between regular and narrow widths.
            editorLayout {
                source
                if format != .pascal && showPreview {
                    Color.secondary.opacity(0.25)
                        .frame(width: sizeClass == .regular ? 1 : nil,
                               height: sizeClass == .regular ? nil : 1)
                    preview.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if format == .pascal && showSyntaxTree {
                    Divider()
                    syntaxPane.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if showProblems {
                Divider()
                problems.frame(height: showSyntaxTree ? 75 : 170)
            }
        }
        // Place the panel above the keyboard even when Problems leaves the
        // source viewport too short to contain the whole suggestion list.
        .overlay(alignment: .bottom) {
            if let results = memberResults {
                VStack(spacing: 0) {
                    HStack {
                        Text("Members").font(.headline)
                        Spacer()
                        Button("Done", action: dismissCompletions)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    if results.rows.isEmpty {
                        Text("No matching members")
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 8)
                    } else {
                        completionList(results)
                            .frame(height: min(CGFloat(results.rows.count) * 48, 192))
                    }
                }
                .frame(maxWidth: 420)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .shadow(radius: 4)
                .padding(8)
            }
        }
    }

    @ToolbarContentBuilder
    private var editorToolbar: some ToolbarContent {
        if format == .pascal {
            ToolbarItemGroup(placement: .topBarLeading) {
                Button("Document Outline", systemImage: "list.bullet.rectangle") {
                    showPascalOutline()
                }
                .accessibilityIdentifier("PascalDocumentOutline")
                .disabled(services.sourceGeneration != generation || textActions.isComposing)
                Button("Syntax Tree", systemImage: "point.3.connected.trianglepath.dotted") {
                    showSyntaxTree.toggle()
                }
                .accessibilityIdentifier("PascalSyntaxTree")
                Button("Expand Selection", systemImage: "arrow.up.left.and.arrow.down.right") {
                    Task { await expandPascalSelection() }
                }
                .accessibilityIdentifier("ExpandPascalSelection")
                .disabled(pascalNavigationDisabled)
                Button("Fold Syntax", systemImage: "chevron.up.chevron.down") {
                    Task { await foldPascalSyntax() }
                }
                .accessibilityIdentifier("FoldPascalSyntax")
                .disabled(pascalNavigationDisabled)
                if !activeFolds.isEmpty {
                    Button("Unfold All", systemImage: "arrow.up.and.down.text.horizontal") {
                        foldedRanges = []
                    }
                    .accessibilityIdentifier("UnfoldPascalSyntax")
                }
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if format == .dot { exportMenu }
            if format == .pascal {
                Button("Go to Definition", systemImage: "arrow.turn.down.right") {
                    Task { await navigatePascal(.definition) }
                }
                .accessibilityIdentifier("GoToDefinition")
                .disabled(pascalNavigationDisabled)
                Button("Find References", systemImage: "magnifyingglass") {
                    Task { await navigatePascal(.references) }
                }
                .accessibilityIdentifier("FindReferences")
                .disabled(pascalNavigationDisabled)
                Button("Rename Symbol", systemImage: "pencil") {
                    Task { await prepareRename() }
                }
                .accessibilityIdentifier("RenameSymbol")
                .disabled(pascalNavigationDisabled)
                Button("Complete", systemImage: "text.badge.plus") {
                    requestPascalCompletion()
                }
                .accessibilityIdentifier("CompletePascal")
                .disabled(pascalNavigationDisabled)
                Button("Symbol Information", systemImage: "info.circle") {
                    Task { await showPascalSymbolInformation() }
                }
                .accessibilityIdentifier("PascalSymbolInformation")
                .disabled(pascalNavigationDisabled)
            }
            Button("Undo", systemImage: "arrow.uturn.backward") { textActions.undo() }
                .disabled(!textActions.canUndo).accessibilityIdentifier("UndoEdit")
            Button("Redo", systemImage: "arrow.uturn.forward") { textActions.redo() }
                .disabled(!textActions.canRedo).accessibilityIdentifier("RedoEdit")
            Button { showProblems.toggle() } label: {
                Label("Problems", systemImage: "exclamationmark.bubble")
            }
            .accessibilityIdentifier("ToggleProblems")
            if format != .pascal {
                Button { showPreview.toggle() } label: {
                    Label("Preview", systemImage: "sidebar.right")
                }
            }
        }
    }

    private var pascalNavigationDisabled: Bool {
        services.sourceGeneration != generation || textActions.isComposing || lookingUpPascalLocation
    }

    private var activeFolds: [NSRange] {
        foldGeneration == generation ? foldedRanges : []
    }

    private var syntaxPane: some View {
        PadSyntaxInspector(
            presentation: syntaxPresentation?.revision == generation ? syntaxPresentation : nil,
            selection: selection,
            close: { showSyntaxTree = false },
            reveal: { range in
                guard syntaxPresentation?.revision == currentGeneration(), !textActions.isComposing else { return }
                selection = NSRange(location: range.location, length: range.length)
            })
            .task(id: services.sourceGeneration) {
                guard services.sourceGeneration == generation else { return }
                let analysis = services.analysis
                let inspection = try? await services.pascalSyntax(in: snapshot)
                guard !Task.isCancelled, generation == currentGeneration() else { return }
                syntaxPresentation = PadSyntaxPresentation(snapshot: snapshot, inspection: inspection, analysis: analysis)
            }
    }

    @MainActor
    private func expandPascalSelection() async {
        guard !pascalNavigationDisabled, let editor = textActions.view,
              editor.markedTextRange == nil, generation == currentGeneration() else { return }
        let origin = editor.selectedRange
        lookingUpPascalLocation = true
        defer { lookingUpPascalLocation = false }

        let range = try? await services.pascalExpandedSelection(origin, in: snapshot)
        guard generation == currentGeneration(), textActions.view === editor,
              editor.selectedRange == origin, editor.markedTextRange == nil else { return }
        guard let range else {
            showExpansionUnavailable = true
            return
        }
        selection = range
    }

    @MainActor
    private func foldPascalSyntax() async {
        guard !pascalNavigationDisabled, let editor = textActions.view,
              editor.markedTextRange == nil, generation == currentGeneration() else { return }
        let origin = editor.selectedRange
        lookingUpPascalLocation = true
        defer { lookingUpPascalLocation = false }
        let range = try? await services.pascalFold(at: origin, in: snapshot)
        guard generation == currentGeneration(), textActions.view === editor,
              editor.selectedRange == origin, editor.markedTextRange == nil else { return }
        guard let range else {
            showFoldUnavailable = true
            return
        }
        if NSLocationInRange(origin.location, range) || NSIntersectionRange(origin, range).length > 0 {
            selection = NSRange(location: range.location - 1, length: 0)
        }
        foldedRanges = activeFolds.filter { NSIntersectionRange($0, range).length == 0 } + [range]
        foldGeneration = generation
    }

    @MainActor
    private func navigatePascal(_ query: PadPascalNavigation) async {
        guard !pascalNavigationDisabled, let editor = textActions.view,
              editor.markedTextRange == nil, generation == currentGeneration() else { return }
        let origin = editor.selectedRange
        lookingUpPascalLocation = true
        defer { lookingUpPascalLocation = false }

        let locations = try? await services.pascalLocations(query, at: origin.location, in: snapshot)
        // An edit or a caret move during lookup belongs to the user.
        guard generation == currentGeneration(), textActions.view === editor,
              editor.selectedRange == origin, editor.markedTextRange == nil else { return }
        let map = SourceLineMap(snapshot.text)
        switch query {
        case .definition:
            guard let location = locations?.first, let range = map.sourceRange(location.range) else {
                showDefinitionUnavailable = true
                return
            }
            selection = NSRange(location: range.location, length: range.length)
        case .references:
            let source = snapshot.text as NSString
            let rows = (locations ?? []).compactMap { location -> SourceLocationRow? in
                guard let range = map.sourceRange(location.range) else { return nil }
                let highlight = NSRange(location: range.location, length: range.length)
                let line = source.substring(with: source.lineRange(for: highlight))
                return SourceLocationRow(range: highlight, position: location.range.start,
                                         title: line.trimmingCharacters(in: .whitespacesAndNewlines))
            }.sorted { $0.range.location < $1.range.location }
            sourceLocations = SourceLocations(generation: generation, kind: .references, rows: rows)
        }
    }

    @MainActor
    private func showPascalSymbolInformation() async {
        guard !pascalNavigationDisabled, let editor = textActions.view,
              editor.markedTextRange == nil, generation == currentGeneration() else { return }
        let origin = editor.selectedRange
        let position = SourceLineMap(snapshot.text).position(of: origin.location)
        lookingUpPascalLocation = true
        defer { lookingUpPascalLocation = false }

        let information: String
        do {
            information = try await services.pascalHover(at: position)?.contents
                ?? "No Pascal symbol at this position."
        } catch is CancellationError {
            return
        } catch {
            information = "Symbol information could not be loaded. Try again."
        }
        guard generation == currentGeneration(), textActions.view === editor,
              editor.selectedRange == origin, editor.markedTextRange == nil else { return }
        symbolInformation = information
    }

    private struct CompletionResult: Identifiable {
        let item: ToolingCompletionItem
        let range: NSRange
        var id: String { item.id }
    }

    private struct CompletionResults: Identifiable {
        let id = UUID()
        let snapshot: SourceSnapshot
        let origin: NSRange
        let rows: [CompletionResult]
    }

    private struct MemberHighlight: Equatable {
        let revision: SourceRevision
        let caret: Int
        let fieldID: String?
        let source: String
    }

    private struct MemberCompletion {
        let id = UUID()
        let throughDot: String
        let afterCaret: String
        let start: Int
        var candidates: [ToolingCompletionItem]?

        // Keep the provider's receiver context valid while the user edits only
        // the member prefix. Compare unchanged source as bytes.
        func context(in source: String, at caret: NSRange) -> (prefix: String, range: NSRange)? {
            let end = source.utf16.count - afterCaret.utf16.count
            guard caret.length == 0, caret.location >= start, caret.location <= end,
                  source.utf8.starts(with: throughDot.utf8),
                  source.utf8.reversed().starts(with: afterCaret.utf8.reversed()) else { return nil }
            let source = source as NSString
            let range = NSRange(location: start, length: end - start)
            let member = source.substring(with: range)
            guard member.isEmpty || member.range(of: #"^[A-Za-z_][A-Za-z_0-9]*\z"#,
                                                 options: .regularExpression) != nil else { return nil }
            // A caret inside the member filters by the text to its left.
            // Acceptance replaces the whole member, including text to its right.
            let prefix = source.substring(with: NSRange(location: start, length: caret.location - start))
            return (prefix, range)
        }
    }

    private func beginMemberCompletion(at caret: NSRange) {
        beginMemberCompletion(start: caret.location, end: caret.location)
    }

    private func beginMemberCompletion(start: Int, end: Int) {
        let source = text as NSString
        memberCompletion = MemberCompletion(throughDot: source.substring(to: start),
                                            afterCaret: source.substring(from: end), start: start)
        selectedCompletionID = nil
    }

    private func restoreMemberCompletion(at caret: NSRange) {
        memberCompletion = nil
        let source = text as NSString
        let offset = NSMaxRange(caret)
        guard offset <= source.length else { return }
        let before = NSRange(location: 0, length: offset)
        let after = NSRange(location: offset, length: source.length - offset)
        // Find the member spelling around the restored caret. The provider
        // still determines whether this dot has a record receiver.
        let dotAndPrefix = source.range(of: #"\.(?:[A-Za-z_][A-Za-z_0-9]*)?\z"#,
                                       options: .regularExpression, range: before)
        guard dotAndPrefix.location != NSNotFound else { return }
        let suffix = source.range(of: #"[A-Za-z_0-9]*"#, options: [.regularExpression, .anchored], range: after)
        if caret.length != 0, let editor = textActions.view {
            // Native Undo can select the restored text. Continue typing after it.
            editor.selectedRange = NSRange(location: offset, length: 0)
            selection = editor.selectedRange
        }
        beginMemberCompletion(start: dotAndPrefix.location + 1, end: offset + suffix.length)
        selectedCompletionID = memberHighlights.last {
            $0.caret == offset && $0.source.utf8.elementsEqual(text.utf8)
        }?.fieldID
    }

    private func dismissInvalidMemberCompletion() {
        guard let memberCompletion, let editor = textActions.view else { return }
        if memberCompletion.context(in: text, at: editor.selectedRange) == nil {
            self.memberCompletion = nil
        }
    }

    private func loadMemberCandidates() async {
        guard !Task.isCancelled, let memberCompletion, memberCompletion.candidates == nil,
              services.sourceGeneration == generation, generation == currentGeneration(),
              let editor = textActions.view, editor.isFirstResponder, editor.markedTextRange == nil,
              memberCompletion.context(in: snapshot.text, at: editor.selectedRange) != nil else { return }
        let position = SourceLineMap(snapshot.text).position(of: editor.selectedRange.location)
        // The Pascal provider returns the receiver's complete field set. With
        // the receiver and surrounding source fixed, filtering needs no parse.
        let fields = (try? await services.pascalCompletions(at: position))?.filter { $0.kind == .field }
        guard !Task.isCancelled, generation == currentGeneration(),
              self.memberCompletion?.id == memberCompletion.id,
              editor.isFirstResponder, editor.markedTextRange == nil,
              memberCompletion.context(in: snapshot.text, at: editor.selectedRange) != nil else { return }
        if let fields, !fields.isEmpty {
            self.memberCompletion?.candidates = fields
        } else {
            self.memberCompletion = nil
        }
    }

    private var memberResults: CompletionResults? {
        guard let memberCompletion, let candidates = memberCompletion.candidates,
              generation == currentGeneration(), !textActions.isComposing,
              let context = memberCompletion.context(in: snapshot.text, at: selection) else { return nil }
        let prefix = context.prefix.lowercased()
        let rows = candidates.filter { $0.label.lowercased().hasPrefix(prefix) }
            .map { CompletionResult(item: $0, range: context.range) }
        return CompletionResults(snapshot: snapshot, origin: selection, rows: rows)
    }

    private var memberHighlight: MemberHighlight? {
        guard let results = memberResults else { return nil }
        return MemberHighlight(revision: results.snapshot.revision, caret: results.origin.location,
                               fieldID: highlightedCompletion(in: results)?.id, source: results.snapshot.text)
    }

    private func memberCompletionCommands() -> PadMemberCompletionCommands? {
        guard let results = memberResults else { return nil }
        return PadMemberCompletionCommands(
            move: results.rows.isEmpty ? nil : { moveCompletion(in: results, by: $0) },
            accept: results.rows.isEmpty ? nil : { acceptSelectedCompletion(from: results) },
            dismiss: dismissCompletions,
            acceptAndContinue: {
                guard let selected = highlightedCompletion(in: results) else { return false }
                return applyCompletion(selected, from: results, continueWithDot: true)
            }
        )
    }

    private func requestPascalCompletion() {
        memberCompletion = nil
        Task { await completePascal() }
    }

    @MainActor
    private func completePascal() async {
        guard !pascalNavigationDisabled, let editor = textActions.view,
              editor.markedTextRange == nil, generation == currentGeneration() else { return }
        let origin = editor.selectedRange
        let map = SourceLineMap(snapshot.text)
        lookingUpPascalLocation = true
        defer { lookingUpPascalLocation = false }

        let items = try? await services.pascalCompletions(at: map.position(of: origin.location))
        guard generation == currentGeneration(), textActions.view === editor,
              editor.selectedRange == origin, editor.markedTextRange == nil else { return }

        let source = snapshot.text as NSString
        let before = NSRange(location: 0, length: origin.location)
        let after = NSRange(location: origin.location, length: source.length - origin.location)
        let prefix = origin.length == 0
            ? source.range(of: "[A-Za-z_][A-Za-z_0-9]*\\z", options: .regularExpression, range: before)
            : NSRange(location: NSNotFound, length: 0)
        let typed = prefix.location == NSNotFound ? "" : source.substring(with: prefix)
        // Only extend into the suffix of an identifier already being typed.
        // The provider owns grammar and receiver context; this is editor replacement policy.
        let suffix = typed.isEmpty ? 0
            : source.range(of: "[A-Za-z_0-9]*", options: [.regularExpression, .anchored], range: after).length
        let fallback = typed.isEmpty ? origin : NSRange(location: prefix.location, length: prefix.length + suffix)
        let rows = (items ?? []).compactMap { item -> CompletionResult? in
            if let explicit = item.replacementRange {
                guard let range = map.sourceRange(explicit), range.location <= origin.location,
                      NSMaxRange(origin) <= range.upperBound else { return nil }
                return CompletionResult(item: item, range: NSRange(location: range.location, length: range.length))
            }
            guard item.label.lowercased().hasPrefix(typed.lowercased()) else { return nil }
            return CompletionResult(item: item, range: fallback)
        }
        selectedCompletionID = nil
        completionResults = CompletionResults(snapshot: snapshot, origin: origin, rows: rows)
    }

    private func completionsPane(_ results: CompletionResults) -> some View {
        NavigationStack {
            Group {
                if results.rows.isEmpty {
                    ContentUnavailableView("No completions here", systemImage: "text.badge.plus")
                } else {
                    completionList(results)
                }
            }
            .background {
                CompletionKeys(
                    move: { moveCompletion(in: results, by: $0) },
                    accept: { acceptSelectedCompletion(from: results) },
                    dismiss: dismissCompletions
                )
                .frame(width: 1, height: 1)
            }
            .navigationTitle("Completions")
            .toolbar {
                Button("Done", action: dismissCompletions)
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private func highlightedCompletion(in results: CompletionResults) -> CompletionResult? {
        results.rows.first { $0.id == selectedCompletionID } ?? results.rows.first
    }

    private func moveCompletion(in results: CompletionResults, by movement: PadCompletionMovement) {
        guard let current = highlightedCompletion(in: results),
              let index = results.rows.firstIndex(where: { $0.id == current.id }) else { return }
        let next = movement.destination(from: index, lastIndex: results.rows.count - 1, pageSize: completionPageSize)
        selectedCompletionID = results.rows[next].id
    }

    private func acceptSelectedCompletion(from results: CompletionResults) {
        guard let selected = highlightedCompletion(in: results) else { return }
        acceptCompletion(selected, from: results)
    }

    private struct CompletionReveal: Equatable {
        let revision: SourceRevision
        let caret: NSRange
        let highlightedID: String?
    }

    private func completionList(_ results: CompletionResults) -> some View {
        let rowHeight = completionRowHeight
        let reveal = CompletionReveal(revision: results.snapshot.revision, caret: results.origin,
                                      highlightedID: highlightedCompletion(in: results)?.id)
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(results.rows) { result in
                        let selected = result.id == reveal.highlightedID
                        Button {
                            acceptCompletion(result, from: results)
                        } label: {
                            LabeledContent(result.item.label, value: result.item.detail)
                                .padding(.horizontal, 16)
                                .frame(minHeight: rowHeight)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("PascalCompletion-\(result.item.label)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .background(selected ? Color.accentColor.opacity(0.18) : .clear)
                        .id(result.id)
                    }
                }
            }
            .onGeometryChange(for: Int.self) { geometry in
                // The inline list and sheet have different viewport heights.
                max(1, Int(geometry.size.height / rowHeight))
            } action: { pageSize in
                completionPageSize = pageSize
            }
            .task(id: reveal) {
                // A restored list may have just appeared, and filtering can
                // move the highlighted row even when its ID stays the same.
                await Task.yield()
                guard !Task.isCancelled, let id = reveal.highlightedID else { return }
                scroll.scrollTo(id, anchor: .center)
            }
        }
    }

    private func dismissCompletions() {
        completionResults = nil
        memberCompletion = nil
    }

    private func restoreCompletionEditorFocus() {
        // The sheet still owns the keyboard until dismissal finishes.
        guard let editor = textActions.view, editor.window != nil else { return }
        editor.becomeFirstResponder()
    }

    private func acceptCompletion(_ result: CompletionResult, from results: CompletionResults) {
        _ = applyCompletion(result, from: results)
    }

    private func applyCompletion(_ result: CompletionResult, from results: CompletionResults,
                                 continueWithDot: Bool = false) -> Bool {
        guard results.snapshot.revision.rawValue == currentGeneration(),
              let editor = textActions.view, editor.selectedRange == results.origin else { return false }
        let replacement = result.item.insertText + (continueWithDot ? "." : "")
        guard textActions.replace(result.range, with: replacement,
                                  expectedSource: results.snapshot.text,
                                  actionName: "Accept Completion") else { return false }
        dismissCompletions()
        if continueWithDot {
            beginMemberCompletion(at: editor.selectedRange)
        }
        return true
    }

    private struct RenameRequest {
        let generation: UInt64
        let offset: Int
        let position: ToolingPosition
    }

    @MainActor
    private func prepareRename() async {
        guard !pascalNavigationDisabled, let editor = textActions.view,
              editor.markedTextRange == nil, generation == currentGeneration() else { return }
        let origin = editor.selectedRange
        let position = SourceLineMap(snapshot.text).position(of: origin.location)
        lookingUpPascalLocation = true
        defer { lookingUpPascalLocation = false }

        let target = try? await services.preparePascalRename(at: position)
        guard generation == currentGeneration(), textActions.view === editor,
              editor.selectedRange == origin, editor.markedTextRange == nil else { return }
        guard let target else {
            renameFailure = "Place the caret on a Pascal name declared in this file."
            return
        }
        proposedName = target.placeholder
        renameRequest = RenameRequest(generation: generation, offset: origin.location, position: position)
        showRename = true
    }

    @MainActor
    private func rename(_ request: RenameRequest, to name: String) async {
        guard request.generation == generation, request.generation == currentGeneration(),
              !pascalNavigationDisabled else { return }
        lookingUpPascalLocation = true
        defer { lookingUpPascalLocation = false }
        do {
            let edits = try await services.pascalRename(at: request.position, to: name)
            guard request.generation == currentGeneration(), !edits.isEmpty else { return }
            let batch = SourceEditBatch(baseRevision: snapshot.revision,
                replacements: edits.sorted { $0.range.location > $1.range.location }.map {
                    .init(range: $0.range, replacement: $0.replacement)
                })
            let change = try batch.applying(to: snapshot)
            guard !change.after.text.utf8.elementsEqual(snapshot.text.utf8) else { return }
            // Commit the validated batch through one UIKit replacement and undo entry.
            textActions.replace(NSRange(location: 0, length: snapshot.text.utf16.count),
                                with: change.after.text, expectedSource: snapshot.text,
                                actionName: "Rename Symbol",
                                caret: change.newOffset(forOldOffset: request.offset))
        } catch is CancellationError {
        } catch {
            guard request.generation == currentGeneration() else { return }
            renameFailure = (error as? ToolingRenameError)?.reason ?? error.localizedDescription
        }
    }

    private func showPascalOutline() {
        guard generation == currentGeneration(), services.sourceGeneration == generation,
              textActions.view?.markedTextRange == nil else { return }
        let map = SourceLineMap(snapshot.text)
        let source = snapshot.text as NSString
        // The provider marks bound declarations in its existing analysis.
        // Keep its ranges and lexical spelling instead of scanning source for names.
        let rows = services.tokens.compactMap { token -> SourceLocationRow? in
            guard token.modifiers.contains("declaration"), token.range.upperBound <= source.length else { return nil }
            let range = NSRange(location: token.range.location, length: token.range.length)
            let name = source.substring(with: range)
            let kind = switch token.classification {
            case "module": "Program"
            case "function": "Routine"
            default: token.classification.capitalized
            }
            return SourceLocationRow(range: range, position: map.position(of: range.location),
                                     title: name, detail: kind)
        }
        sourceLocations = SourceLocations(generation: generation, kind: .outline, rows: rows)
    }

    private struct SourceLocationRow: Identifiable {
        let range: NSRange
        let position: ToolingPosition
        let title: String
        var detail: String? = nil
        var id: NSRange { range }
        var location: String { "\(position.line + 1):\(position.character + 1)" }
    }

    private struct SourceLocations: Identifiable {
        enum Kind {
            case references, outline

            var title: String { self == .outline ? "Document Outline" : "References" }
            var emptyMessage: String { self == .outline ? "No declarations found" : "No references found" }
            var icon: String { self == .outline ? "list.bullet.rectangle" : "magnifyingglass" }
            var rowIdentifier: String { self == .outline ? "PascalDeclaration" : "PascalReference" }
        }

        let id = UUID()
        let generation: UInt64
        let kind: Kind
        let rows: [SourceLocationRow]
    }

    private func sourceLocationsPane(_ results: SourceLocations) -> some View {
        NavigationStack {
            Group {
                if results.rows.isEmpty {
                    ContentUnavailableView(results.kind.emptyMessage, systemImage: results.kind.icon)
                } else {
                    List(results.rows) { row in
                        Button {
                            sourceLocations = nil
                            // A result's UTF-16 range belongs to the queried revision.
                            guard results.generation == currentGeneration() else { return }
                            selection = row.range
                        } label: {
                            LabeledContent {
                                Text(row.location)
                            } label: {
                                Text(row.title)
                                if let detail = row.detail { Text(detail) }
                            }
                        }
                        .accessibilityIdentifier("\(results.kind.rowIdentifier)-\(row.location)")
                    }
                }
            }
            .navigationTitle(results.kind.title)
            .toolbar { Button("Done") { sourceLocations = nil } }
        }
    }

    private var editorLayout: AnyLayout {
        sizeClass == .regular ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
    }

    @ViewBuilder
    private var exportMenu: some View {
        Menu {
            Button("Export as HTML…") { export(.html) }
            Button("Export as PDF…") { export(.pdf) }
        } label: {
            Label("Export", systemImage: "square.and.arrow.up")
        }
        .accessibilityIdentifier("Export")
        .disabled(services.drawing == nil || services.drawingGeneration != currentGeneration())
    }

    private var exportErrorPresented: Binding<Bool> {
        Binding(
            get: { exporter.errorMessage != nil },
            set: { if !$0 { exporter.errorMessage = nil } })
    }

    private func export(_ format: PadExportFormat) {
        guard let drawing = services.drawing,
              services.drawingGeneration == currentGeneration()
        else { return }
        exporter.export(format, drawing: drawing, documentName: documentName)
    }

    private var pascalRecoveryHints: [PadRecoveryHint] {
        guard format == .pascal, !textActions.isComposing,
              services.sourceGeneration == currentGeneration(),
              let analysis = services.analysis else { return [] }
        return PadRecoveryHint.make(from: analysis.recoveryEdits, sourceLength: snapshot.utf16Count)
    }

    private var source: some View {
        PadTextView(text: $text, selection: $selection, stickyRoutine: $stickyRoutine,
                    routines: services.sourceGeneration == currentGeneration() ? services.pascalRoutines : [],
                    supportsFolding: format == .pascal,
                    foldedRanges: activeFolds, recoveryHints: pascalRecoveryHints,
                    applyRecoveryHint: apply,
                    diagnostics: format == .pascal && services.sourceGeneration == currentGeneration()
                        ? services.analysis?.diagnostics ?? [] : [],
                    activeDiagnosticID: activeProblemID, revealDiagnostic: revealProblem,
                    navigateProblem: navigateProblem, selectedQuickFix: selectedProblemQuickFix,
                    canComplete: { !pascalNavigationDisabled && generation == currentGeneration() },
                    complete: requestPascalCompletion,
                    didInsertPascalDot: beginMemberCompletion,
                    didRestorePascalEdit: restoreMemberCompletion,
                    memberCompletionCommands: memberCompletionCommands,
                    tokens: services.sourceGeneration == currentGeneration() ? services.tokens : [], actions: textActions)
            .accessibilityIdentifier("SourceEditor")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                if format == .pascal, services.sourceGeneration == currentGeneration(), let stickyRoutine {
                    Text(stickyRoutine.title)
                        .font(.system(.callout, design: .monospaced))
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.regularMaterial)
                        .accessibilityIdentifier("PascalStickyRoutine")
                        .allowsHitTesting(false)
                }
            }

    }

    private var preview: some View {
        VStack {
            if format == .markdown {
                if services.sourceGeneration == currentGeneration(), let html = services.html {
                    PadMarkdownPreview(html: html)
                } else {
                    Text(services.message ?? "Updating preview…")
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                if let message = services.message {
                    Text(services.drawing != nil && services.drawingGeneration != currentGeneration()
                         ? "Showing the previous graph. " + message : message)
                        .font(.callout).foregroundStyle(.secondary).padding()
                }
                if let drawing = services.drawing {
                    PadGraph(drawing: drawing) { range in
                        guard services.drawingGeneration == currentGeneration() else { return }
                        selection = NSRange(location: range.location, length: range.length)
                    }
                } else {
                    Text("Graph preview").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private var problems: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("Problems").font(.headline)
                    #if DEBUG
                    .accessibilityValue(services.latePascalResultTestPhase ?? "")
                    #endif
                if format == .pascal {
                    problemNavigation
                    Spacer()
                }
            }
            .zIndex(1)
            if services.sourceGeneration == currentGeneration(), let analysis = services.analysis {
                let repairs = problemRepairs(in: analysis)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(analysis.diagnostics) { diagnostic in
                                if format == .pascal {
                                    VStack(alignment: .leading, spacing: 4) {
                                        let linked = repairs.linked[diagnostic.id] ?? []
                                        problemRow(diagnostic, repairs: linked)
                                        repairButtons(linked)
                                            .controlSize(.small)
                                    }
                                    .accessibilityElement(children: .contain)
                                    .accessibilityIdentifier("ProblemGroup-\(diagnostic.id)")
                                    .id(diagnostic.id)
                                } else {
                                    problemRow(diagnostic).id(diagnostic.id)
                                }
                            }
                            if format == .pascal, !repairs.unlinked.isEmpty {
                                Text("Other repairs").foregroundStyle(.secondary)
                            }
                            repairButtons(repairs.unlinked)
                            if analysis.diagnostics.isEmpty { Text("No problems").foregroundStyle(.secondary) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .clipped()
                    .contentShape(.interaction, Rectangle())
                    .accessibilityIdentifier("PadProblemsList")
                    .onChange(of: activeProblemID, initial: true) { _, id in
                        if let id { proxy.scrollTo(id, anchor: .top) }
                    }
                }
            } else {
                Text("Checking…").foregroundStyle(.secondary)
            }
        }.padding()
    }

    private var problemNavigation: some View {
        let available = services.sourceGeneration == currentGeneration() &&
            services.analysis?.diagnostics.isEmpty == false && !textActions.isComposing
        return HStack(spacing: 4) {
            Button { navigateProblem(.previous) } label: {
                Label("Previous Problem", systemImage: "chevron.up")
                    .frame(width: 44, height: 32)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("PreviousPascalProblem")
            Button { navigateProblem(.next) } label: {
                Label("Next Problem", systemImage: "chevron.down")
                    .frame(width: 44, height: 32)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("NextPascalProblem")
        }
        .labelStyle(.iconOnly)
        .disabled(!available)
    }

    private func navigateProblem(_ direction: PadProblemDirection) {
        guard services.sourceGeneration == currentGeneration(), !textActions.isComposing,
              let diagnostics = services.analysis?.diagnostics, !diagnostics.isEmpty else { return }
        let index: Int
        if let current = diagnostics.firstIndex(where: { $0.id == activeProblemID }) {
            index = switch direction {
            case .previous: current == 0 ? diagnostics.count - 1 : current - 1
            case .next: (current + 1) % diagnostics.count
            }
        } else {
            index = direction == .next ? 0 : diagnostics.count - 1
        }
        revealProblem(diagnostics[index])
    }

    private func selectedProblemQuickFix() -> LanguageProviderRecoveryEdit? {
        guard format == .pascal, !textActions.isComposing,
              services.sourceGeneration == currentGeneration(),
              let id = activeProblemID, let analysis = services.analysis else { return nil }
        // Use the first quick fix displayed under the selected diagnostic.
        return problemRepairs(in: analysis).linked[id]?.first
    }

    private func problemRepairs(in analysis: LanguageProviderAnalysis)
        -> (linked: [String: [LanguageProviderRecoveryEdit]], unlinked: [LanguageProviderRecoveryEdit]) {
        let available = analysis.recoveryEdits.filter { replacement($0) != nil }
        guard format == .pascal else { return ([:], available) }
        let diagnosticIDs = Set(analysis.diagnostics.map(\.id))
        var linked: [String: [LanguageProviderRecoveryEdit]] = [:]
        var unlinked: [LanguageProviderRecoveryEdit] = []
        var seen: Set<LanguageProviderRecoveryEdit> = []
        for edit in available where seen.insert(edit).inserted {
            if let id = edit.diagnosticID, diagnosticIDs.contains(id) {
                linked[id, default: []].append(edit)
            } else {
                unlinked.append(edit)
            }
        }
        return (linked, unlinked)
    }

    private func repairButtons(_ edits: [LanguageProviderRecoveryEdit]) -> some View {
        ForEach(Array(edits.enumerated()), id: \.offset) { _, edit in
            Button(repairTitle(edit)) { apply(edit) }
                .disabled(textActions.isComposing)
        }
    }

    @ViewBuilder
    private func problemRow(_ diagnostic: LanguageProviderDiagnostic,
                            repairs: [LanguageProviderRecoveryEdit] = []) -> some View {
        let selected = activeProblemID == diagnostic.id
        let range = NSRange(location: diagnostic.range.location, length: diagnostic.range.length)
        let excerpt = format == .pascal ? diagnosticExcerpt(range, generation) : nil
        let expected = excerpt.map { _ in
            pascalExpectedTokenPreview(diagnostic.expected, preferStatementSeparator: prefersPascalStatementSeparator(diagnostic))
        } ?? pascalExpectedTokenList(diagnostic.expected)
        let (message, includesExpected) = problemMessage(diagnostic, repairs: repairs, expected: expected)
        if let excerpt {
            PadDiagnosticRow(diagnostic: diagnostic, message: message, excerpt: excerpt, documentName: documentName,
                             selected: selected, expectedPreview: includesExpected ? "" : expected, reveal: { revealProblem(diagnostic) })
        } else {
            Button(message) { revealProblem(diagnostic) }
                .buttonStyle(.plain)
                .background(selected ? Color.accentColor.opacity(0.22) : .clear)
                .accessibilityIdentifier("Problem-\(diagnostic.id)")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityValue(selected ? "Selected problem" : "")
        }
    }

    private func problemMessage(_ diagnostic: LanguageProviderDiagnostic,
                                repairs: [LanguageProviderRecoveryEdit],
                                expected: String) -> (text: String, includesExpected: Bool) {
        // A linked repair supplies the spelling without interpreting parser
        // messages. Insertion text can include spacing for the actual edit.
        for repair in repairs where repair.range == diagnostic.range {
            switch repair.action {
            case .delete(_, let range):
                if let spelling = authoredRepairText(in: range) {
                    return ("Unexpected “\(spelling)”.", false)
                }
            case .insert(let text, _), .replace(_, _, let text):
                guard repair.range.isEmpty else { continue }
                let spelling = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !spelling.isEmpty { return ("Missing “\(spelling)”.", false) }
            default:
                break
            }
        }
        guard format == .pascal, repairs.isEmpty else { return (diagnostic.message, false) }

        // The provider supplies a range and expected spellings, but no
        // structured reason for these unrepaired errors. Match its headings.
        let tokenHeading = "Unexpected token."
        let endHeading = "Unexpected end of input."
        let sourceHeading: String
        let displayHeading: String
        if diagnostic.message.hasPrefix(tokenHeading), let spelling = authoredRepairText(in: diagnostic.range) {
            sourceHeading = tokenHeading
            displayHeading = "Unexpected “\(spelling)”."
        } else if diagnostic.message.hasPrefix(endHeading), diagnostic.range.isEmpty,
                  diagnostic.range.location == snapshot.utf16Count {
            sourceHeading = endHeading
            displayHeading = endHeading
        } else {
            return (diagnostic.message, false)
        }

        let expectedSentence = expected.isEmpty ? "" : " Expected \(expected)."
        let detail = diagnostic.message.dropFirst(sourceHeading.count)
        return (displayHeading + expectedSentence + detail, !expected.isEmpty)
    }

    private func prefersPascalStatementSeparator(_ diagnostic: LanguageProviderDiagnostic) -> Bool {
        guard diagnostic.expected.contains(";") else { return false }
        let precedingTokens = services.tokens.reversed().lazy.filter {
            $0.range.upperBound <= diagnostic.range.location && $0.classification != "comment"
        }
        let expectsElse = diagnostic.expected.contains("else")
        let lastToken = precedingTokens.first
        let lastSpelling = lastToken.flatMap { authoredRepairText(in: $0.range) }
        if !expectsElse {
            // A bare procedure name can also start an assignment or an
            // argument list. After a call's closing parenthesis, the parser
            // offers statement followers instead of expression operators.
            if diagnostic.expected.contains(":="), diagnostic.expected.contains("(") { return true }
            if lastSpelling == ")", diagnostic.expected.allSatisfy({ [";", "end", "until"].contains($0) }) {
                return true
            }
        }
        let followsEnd = lastToken?.classification == "keyword" && lastSpelling?.lowercased() == "end"
        let canContinueArm = diagnostic.expected.contains("end") && expectsElse
        var canMatchCompletedBody = !expectsElse
        var foundElse = false
        var foundDo = false
        var foundAssignment = false
        let canRankSimpleStatement = !expectsElse && !diagnostic.expected.contains("until")
        guard followsEnd || canContinueArm || canMatchCompletedBody else { return false }

        // An unrepaired error may have no CST for the statement. Match the
        // immediately preceding “end” using provider tokens, or look for an
        // open case when the parser still allows another arm. A top-level
        // “else” followed backward by “then”, or “do” followed backward
        // by its opening keyword, identifies a completed body in the current statement.
        var matchingPreviousEnd = followsEnd
        var matchingUntil = false
        var closedBlocks = 0
        for token in precedingTokens {
            if canMatchCompletedBody, closedBlocks == 0, token.classification == "operator" {
                switch authoredRepairText(in: token.range) {
                case ":=":
                    // The parser already accepts a separator here, so the
                    // assignment has a complete right-hand expression.
                    foundAssignment = canRankSimpleStatement
                case ";":
                    if foundAssignment && !foundElse { return true }
                    canMatchCompletedBody = false
                    if !canContinueArm && !matchingPreviousEnd { return false }
                default:
                    break
                }
            }
            guard token.classification == "keyword" else { continue }
            let keyword = authoredRepairText(in: token.range)?.lowercased()
            switch keyword {
            case "until":
                // A viable statement separator means this condition can end
                // here. Confirm that “until” closes a repeat in this statement.
                if closedBlocks == 0, canMatchCompletedBody { matchingUntil = true }
                closedBlocks += 1
            case "end":
                closedBlocks += 1
            case "begin", "case", "record", "repeat":
                if closedBlocks == 0 {
                    return (canContinueArm && keyword == "case") || (foundAssignment && keyword == "begin")
                }
                closedBlocks -= 1
                if matchingUntil, closedBlocks == 0 {
                    return keyword == "repeat"
                }
                if matchingPreviousEnd, closedBlocks == 0 {
                    if keyword == "case" || (keyword == "begin" && !expectsElse) { return true }
                    matchingPreviousEnd = false
                    if !canContinueArm && !canMatchCompletedBody { return false }
                }
            case "else" where closedBlocks == 0:
                guard canMatchCompletedBody else { return false }
                foundElse = true
            case "then" where closedBlocks == 0 && canMatchCompletedBody:
                return foundElse
            case "do" where closedBlocks == 0 && canMatchCompletedBody:
                foundDo = true
            case "while" where closedBlocks == 0 && canMatchCompletedBody,
                 "for" where closedBlocks == 0 && canMatchCompletedBody,
                 "with" where closedBlocks == 0 && canMatchCompletedBody:
                return foundDo
            case "goto" where closedBlocks == 0 && canMatchCompletedBody:
                return canRankSimpleStatement
            case "if" where closedBlocks == 0:
                return false
            default:
                break
            }
        }
        return false
    }

    private func revealProblem(_ diagnostic: LanguageProviderDiagnostic) {
        guard services.sourceGeneration == currentGeneration(), !textActions.isComposing,
              services.analysis?.diagnostics.contains(diagnostic) == true else { return }
        showProblems = true
        activeProblemID = diagnostic.id
        selection = NSRange(location: diagnostic.range.location, length: diagnostic.range.length)
    }

    private func repairTitle(_ edit: LanguageProviderRecoveryEdit) -> String {
        switch edit.action {
        case .insert(let text, _): "Insert “\(text)”"
        case .replace(_, let range, let text) where range.length == 0: "Insert “\(text)”"
        case .replace(let old, _, let text): "Replace “\(old)” with “\(text)”"
        case .delete(let terminal, let range):
            "Remove “\(format == .pascal ? authoredRepairText(in: range) ?? terminal : terminal)”"
        case .skip: "Remove unexpected text"
        }
    }

    private func authoredRepairText(in range: SourceRange) -> String? {
        guard !range.isEmpty,
              let bounds = range.stringRange(in: snapshot.text, boundaryPolicy: .foundation) else { return nil }
        return String(snapshot.text[bounds])
    }

    private func replacement(_ edit: LanguageProviderRecoveryEdit) -> String? {
        if format == .markdown { return MarkdownAuthoringSession.replacement(for: edit) }
        return switch edit.action {
        case .insert(let text, _), .replace(_, _, let text): text
        case .delete, .skip: ""
        }
    }

    private func apply(_ edit: LanguageProviderRecoveryEdit) {
        guard services.sourceGeneration == currentGeneration(),
              services.analysis?.recoveryEdits.contains(edit) == true else { return }
        let range = NSRange(location: edit.range.location, length: edit.range.length)
        guard NSMaxRange(range) <= (text as NSString).length else { return }
        guard let value = replacement(edit) else { return }
        if format == .pascal {
            textActions.applyPascalRepair(range, with: value, expectedSource: snapshot.text)
        } else {
            textActions.replace(range, with: value, expectedSource: snapshot.text)
        }
    }
}

// The completion sheet owns the same shortcut while it is open.
private struct CompletionKeys: UIViewRepresentable {
    let move: (PadCompletionMovement) -> Void
    let accept: () -> Void
    let dismiss: () -> Void

    func makeUIView(context: Context) -> KeyView { KeyView() }

    func updateUIView(_ view: KeyView, context: Context) {
        view.move = move
        view.accept = accept
        view.dismiss = dismiss
    }

    final class KeyView: UIView {
        var move: ((PadCompletionMovement) -> Void)?
        var accept: (() -> Void)?
        var dismiss: (() -> Void)?
        override var canBecomeFirstResponder: Bool { true }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.becomeFirstResponder()
            }
        }

        override var keyCommands: [UIKeyCommand]? {
            [
                command(UIKeyCommand.inputUpArrow, title: "Previous Completion", action: #selector(selectPrevious)),
                command(UIKeyCommand.inputDownArrow, title: "Next Completion", action: #selector(selectNext)),
                command(UIKeyCommand.inputPageUp, title: "Previous Completion Page", action: #selector(selectPreviousPage)),
                command(UIKeyCommand.inputPageDown, title: "Next Completion Page", action: #selector(selectNextPage)),
                command(UIKeyCommand.inputHome, title: "First Completion", action: #selector(selectFirst)),
                command(UIKeyCommand.inputEnd, title: "Last Completion", action: #selector(selectLast)),
                command("\r", title: "Accept Completion", action: #selector(acceptSelected)),
                command("\t", title: "Accept Completion", action: #selector(acceptSelected)),
                command("k", title: "Accept Completion", modifiers: [.command, .alternate],
                        action: #selector(acceptSelected)),
                command(UIKeyCommand.inputEscape, title: "Dismiss Completions", action: #selector(dismissList))
            ]
        }

        private func command(_ input: String, title: String, modifiers: UIKeyModifierFlags = [],
                             action: Selector) -> UIKeyCommand {
            let command = UIKeyCommand(input: input, modifierFlags: modifiers, action: action)
            command.discoverabilityTitle = title
            command.wantsPriorityOverSystemBehavior = true
            return command
        }

        @objc private func selectPrevious() { move?(.previous) }
        @objc private func selectNext() { move?(.next) }
        @objc private func selectPreviousPage() { move?(.previousPage) }
        @objc private func selectNextPage() { move?(.nextPage) }
        @objc private func selectFirst() { move?(.first) }
        @objc private func selectLast() { move?(.last) }
        @objc private func acceptSelected() { accept?() }
        @objc private func dismissList() { dismiss?() }
    }
}
