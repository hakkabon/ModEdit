import ModEditCore
import DOTRendering
import DOTLanguage
import IncrementalParsing
import LanguageTooling
import Parser
import PascalLanguage
import SwiftUI

#if DEBUG
import UIKit
#endif

struct PadPascalRoutine: Equatable {
    let range: SourceRange
    let headerEnd: Int
    let title: String
}

enum PadPascalNavigation {
    case definition, references
}

/// Presentation state belongs to the native client. Every request has its own
/// identity, so an older task cannot publish after another edit, even if the
/// user returns to the same spelling (edit, undo, edit).
@MainActor
final class PadAnalysis: ObservableObject {
    @Published private(set) var sourceGeneration: UInt64?
    @Published private(set) var analysis: LanguageProviderAnalysis?
    @Published private(set) var tokens: [LanguageProviderToken] = []
    @Published private(set) var pascalRoutines: [PadPascalRoutine] = []
    @Published private(set) var drawing: DOTDrawing?
    @Published private(set) var message: String?
    @Published private(set) var drawingGeneration: UInt64?
    @Published private(set) var html: String?
    private let dot = LanguageToolingDocument(provider: DOTProvider())
    private static let pascalDocumentURI = "language-document://ipad/pascal"
    private lazy var pascalSession = PascalProviderSession(documentURI: Self.pascalDocumentURI)
    private lazy var pascal = LanguageToolingDocument(provider: RetainedPascalProvider(session: pascalSession))

    /// Queries and syntax inspection share the provider's existing parse.
    private struct RetainedPascalProvider: LanguageToolingProvider {
        let session: PascalProviderSession
        var descriptor: LanguageProviderDescriptor { PascalProvider().descriptor }
        func makeToolingSession() -> any LanguageToolingSession { session }
    }
    private let markdown = MarkdownAuthoringSession()
    private let graphSession = DOTProviderSession()
    private let layout = DOTLayout(maximumNodes: DOTPreviewLimits.maximumNodes, maximumEdges: DOTPreviewLimits.maximumEdges)
    private var request = UUID()

    #if DEBUG
    @Published private(set) var latePascalResultTestPhase: String?
    private var heldPascalResult: CheckedContinuation<Void, Never>?
    private let testLatePascalResult = ProcessInfo.processInfo.environment["MODEDIT_UI_TEST_LATE_PASCAL_RESULT"] == "1"
    #endif

    func pascalLocations(_ query: PadPascalNavigation, at offset: Int,
                         in snapshot: SourceSnapshot) async throws -> [ToolingLocation] {
        guard sourceGeneration == snapshot.revision.rawValue,
              await pascal.snapshot?.revision == snapshot.revision else { return [] }
        let position = SourceLineMap(snapshot.text).position(of: offset)
        switch query {
        case .definition:
            guard let location = try await pascal.definition(at: position),
                  location.uri == Self.pascalDocumentURI else { return [] }
            return [location]
        case .references:
            return try await pascal.references(at: position, includeDeclaration: false)
                .filter { $0.uri == Self.pascalDocumentURI }
        }
    }

    func preparePascalRename(at position: ToolingPosition) async throws -> ToolingRenameTarget? {
        try await pascal.prepareRename(at: position)
    }

    func pascalRename(at position: ToolingPosition, to name: String) async throws -> [ToolingTextEdit] {
        try await pascal.rename(at: position, to: name)
    }

    func pascalCompletions(at position: ToolingPosition) async throws -> [ToolingCompletionItem] {
        try await pascal.completions(at: position)
    }

    func pascalHover(at position: ToolingPosition) async throws -> ToolingHover? {
        try await pascal.hover(at: position)
    }

    func pascalSyntax(in snapshot: SourceSnapshot) async throws -> ParseSyntaxInspection? {
        guard sourceGeneration == snapshot.revision.rawValue,
              let syntax = try await pascalSession.inspectSyntax(),
              syntax.revision == snapshot.revision else { return nil }
        return syntax
    }

    func pascalFold(at selection: NSRange, in snapshot: SourceSnapshot) async throws -> NSRange? {
        guard let syntax = try await pascalSyntax(in: snapshot),
              syntax.coverage == .complete else { return nil }
        let foldable: Set<String> = ["compound_statement", "procedure_declaration",
                                     "function_declaration", "record_type",
                                     "case_statement", "repeat_statement"]
        let source = snapshot.text as NSString
        return syntax.rows.compactMap { row -> NSRange? in
            let range = row.range
            guard row.kind == .rule, foldable.contains(row.label), !range.isEmpty,
                  range.location <= selection.location, NSMaxRange(selection) <= range.upperBound,
                  range.upperBound <= source.length else { return nil }
            let opening = source.lineRange(for: NSRange(location: range.location, length: 0))
            let closing = source.lineRange(for: NSRange(location: range.upperBound - 1, length: 0))
            let start = NSMaxRange(opening)
            // Hide complete interior lines. Keep the closing line visible so
            // punctuation or an adjacent statement on that line stays visible.
            guard start < closing.location else { return nil }
            return NSRange(location: start, length: closing.location - start)
        }.min { $0.length < $1.length }
    }

    func pascalExpandedSelection(_ selection: NSRange, in snapshot: SourceSnapshot) async throws -> NSRange? {
        guard let syntax = try await pascalSyntax(in: snapshot) else { return nil }

        let candidates = syntax.rows.compactMap { row -> NSRange? in
            let range = row.range
            guard (row.kind == .rule || row.kind == .terminal), !row.missing, !range.isEmpty,
                  range.upperBound <= snapshot.utf16Count, range.length > selection.length,
                  range.location <= selection.location, NSMaxRange(selection) <= range.upperBound else { return nil }
            return NSRange(location: range.location, length: range.length)
        }
        // Prefer the right-hand range when equally small spans share a caret boundary.
        return candidates.min {
            ($0.length, NSMaxRange($0) == selection.location ? 1 : 0, $0.location)
                < ($1.length, NSMaxRange($1) == selection.location ? 1 : 0, $1.location)
        }
    }

    private func routines(in snapshot: SourceSnapshot) async throws -> [PadPascalRoutine] {
        guard let syntax = try await pascalSession.inspectSyntax(),
              syntax.revision == snapshot.revision, syntax.coverage == .complete else { return [] }
        let source = snapshot.text as NSString
        let introductions = Dictionary(syntax.rows.compactMap { row -> (Int, SourceRange)? in
            guard row.kind == .rule, row.label == "procedure_introduction" || row.label == "function_introduction",
                  !row.range.isEmpty, row.range.upperBound <= source.length else { return nil }
            return (row.range.location, row.range)
        }, uniquingKeysWith: { first, _ in first })
        return syntax.rows.compactMap { row in
            guard row.kind == .rule, row.label == "procedure_declaration" || row.label == "function_declaration",
                  row.range.upperBound <= source.length,
                  let intro = introductions[row.range.location],
                  intro.upperBound <= row.range.upperBound else { return nil }
            let title = source.substring(with: NSRange(location: intro.location, length: intro.length))
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let headerEnd = NSMaxRange(source.lineRange(for: NSRange(location: intro.upperBound - 1, length: 0)))
            guard headerEnd < row.range.upperBound else { return nil }
            return PadPascalRoutine(range: row.range, headerEnd: headerEnd, title: title)
        }
    }

    func refresh(_ text: String, format: PadFormat, generation: UInt64) async {
        guard !Task.isCancelled else { return }
        let id = UUID()
        request = id
        do {
            let snapshot = SourceSnapshot(text: text, revision: .init(generation))
            let pendingPascalChange = format == .pascal
                ? try EditorSourceTransition.change(from: await pascal.snapshot, to: snapshot) : nil
            // A paste spanning several lines already arrives as one edit.
            // Keep the debounce for ordinary typing, including a single Return.
            let insertsMultipleLines = pendingPascalChange?.replacements.contains {
                $0.replacement.split(maxSplits: 2, omittingEmptySubsequences: false, whereSeparator: \.isNewline).count == 3
            } ?? false
            if !insertsMultipleLines { try await Task.sleep(for: .milliseconds(250)) }
            try Task.checkCancellation()
            // Cancellation cannot preempt a provider's synchronous parse. A new
            // request waits for its retained session rather than opening a fresh
            // parser or dropping an edit on documentUpdateInProgress.
            while !Task.isCancelled {
                do {
                    if format == .markdown {
                        let result = try await markdown.update(snapshot)
                        try Task.checkCancellation()
                        guard request == id else { return }
                        analysis = result.analysis
                        tokens = result.tokens
                        html = result.previewHTML
                        message = html == nil ? "Preview exceeds the source-length limit." : nil
                        sourceGeneration = generation
                    } else {
                        let document = format == .pascal ? pascal : dot
                        let previous = await document.snapshot
                        // A provider update may have finished during the debounce.
                        // Reuse the prepared edit only against its original revision.
                        let change: SourceChange? = if let pendingPascalChange, pendingPascalChange.before.revision == previous?.revision {
                            pendingPascalChange
                        } else {
                            try EditorSourceTransition.change(from: previous, to: snapshot)
                        }
                        let result = try await document.update(snapshot, change: change)
                        #if DEBUG
                        // Hold after the provider update, so the newer revision
                        // can analyze and publish through the same document.
                        let holdsResult = testLatePascalResult && format == .pascal
                            && latePascalResultTestPhase == nil && !result.diagnostics.isEmpty
                        defer {
                            if holdsResult { latePascalResultTestPhase = "Older result finished" }
                        }
                        if holdsResult {
                            await withCheckedContinuation { continuation in
                                heldPascalResult = continuation
                                // Paste the fixture exactly, without relying on
                                // synthesized typing for Pascal punctuation.
                                if let corrected = ProcessInfo.processInfo.environment["MODEDIT_UI_TEST_LATE_PASCAL_CORRECTION"] {
                                    UIPasteboard.general.string = corrected
                                }
                                latePascalResultTestPhase = "Older result held"
                            }
                        }
                        #endif
                        try Task.checkCancellation()
                        guard request == id else { return }
                        analysis = result
                        tokens = result.tokens
                        if format == .pascal {
                            pascalRoutines = []
                            sourceGeneration = generation
                            #if DEBUG
                            if result.diagnostics.isEmpty, result.recoveryEdits.isEmpty,
                               let held = heldPascalResult {
                                heldPascalResult = nil
                                held.resume()
                            }
                            #endif
                            // Use the same retained inspection as folding and selection.
                            // An unavailable inspection should not hide diagnostics or tokens.
                            let projected = (try? await routines(in: snapshot)) ?? []
                            guard !Task.isCancelled, request == id else { return }
                            pascalRoutines = projected
                            return
                        }
                        sourceGeneration = generation
                        guard text.utf16.count <= DOTPreviewLimits.maximumSourceLength else {
                            message = "Preview is limited to 65,536 UTF-16 units."
                            return
                        }
                        switch try await graphSession.analyzeGraph(snapshot) {
                        case .graph(let graph):
                            let next = try await layout.draw(graph)
                            try Task.checkCancellation()
                            guard request == id else { return }
                            drawing = next
                            drawingGeneration = generation
                            message = next.scene.nodes.isEmpty ? "This graph has no nodes." : nil
                        case .invalid: message = "Check Problems for the current DOT errors."
                        case .unsupported(let description): message = description
                        }
                    }
                    return
                } catch LanguageToolingError.documentUpdateInProgress {
                    try await Task.sleep(for: .milliseconds(15))
                }
            }
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled, request == id { message = error.localizedDescription }
        }
    }
}
