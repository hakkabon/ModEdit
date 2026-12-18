import MarkdownRendering
import Foundation
import IncrementalParsing
import LanguageTooling
import MarkdownLanguageTooling
import RenderedText

/// A UI-neutral document loop: one retained provider and one incremental prose
/// projection. Clients own debouncing, cancellation, and presentation; grammars,
/// recovery spellings and front-matter boundaries remain language-kit policy.
public actor MarkdownAuthoringSession {
    public struct Result: Sendable {
        public let snapshot: SourceSnapshot
        public let analysis: LanguageProviderAnalysis
        public let tokens: [LanguageProviderToken]
        public let previewHTML: String?
        /// Work evidence for the Markdown projection, independent of provider analysis.
        public let reusedBlocks: Int
        public let parsedUTF16Units: Int
    }
    private let document = LanguageToolingDocument(provider: MarkdownProvider())
    private var projection: MarkdownRenderedText?
    private var updating = false

    public init() {}

    public func update(_ snapshot: SourceSnapshot) async throws -> Result {
        guard !updating else { throw LanguageToolingError.documentUpdateInProgress }
        updating = true
        defer { updating = false }
        let previous = await document.snapshot
        let change = try EditorSourceTransition.change(from: previous, to: snapshot)
        let analysis = try await document.update(snapshot, change: change)
        // The source always remains editable; only projection/preview is capped.
        guard snapshot.text.utf16.count <= PreviewLimits.maximumSourceLength else {
            projection = nil
            return .init(snapshot: snapshot, analysis: analysis, tokens: analysis.tokens,
                         previewHTML: nil, reusedBlocks: 0, parsedUTF16Units: 0)
        }
        // String equality folds canonically equivalent Unicode spellings, but
        // their UTF-16 ranges can differ. Source identity must be byte-exact.
        let unchanged = previous.map { $0.text.utf8.elementsEqual(snapshot.text.utf8) } ?? false
        if !unchanged || projection == nil {
            if var retained = projection, let previous, retained.document.source.utf8.elementsEqual(previous.text.utf8),
               let edit = change?.replacements.first, change?.replacements.count == 1 {
                do {
                    try retained.apply(.init(range: edit.range.lowerBound..<edit.range.upperBound,
                                             replacement: edit.replacement))
                    projection = retained.document.source.utf8.elementsEqual(snapshot.text.utf8) ? retained : nil
                } catch { projection = nil }
            } else { projection = nil }
            // If a projection rejects a transition, reconstruct from accepted
            // source. Never apply the next revision's edit to an older tree.
            if projection == nil { projection = try MarkdownRenderedText(source: snapshot.text) }
        }
        let current = projection!
        // Color semantics come from the same runs as preview, not another
        // Markdown regex grammar. Embedded YAML tokens take priority last.
        let runs: [LanguageProviderToken] = current.document.blocks.flatMap { block in
            block.runs.compactMap { run in
                let a = run.attributes
                let kind: String?
                if a.headingLevel != nil { kind = "heading" }
                else if a.isCode { kind = "code" }
                else if a.isLink { kind = "link" }
                else if a.isStrong { kind = "strong" }
                else if a.isEmphasis { kind = "emphasis" }
                else { kind = nil }
                guard let kind, !run.sourceRange.isEmpty else { return nil }
                return .init(range: .init(run.sourceRange.lowerBound, run.sourceRange.upperBound), classification: kind)
            }
        }
        return .init(snapshot: snapshot, analysis: analysis, tokens: runs + analysis.tokens,
                     previewHTML: PreviewPage.wrap(body: RenderedHTML.render(current.document)),
                     reusedBlocks: unchanged ? current.document.blocks.count : current.lastReusedBlockIDs.count,
                     parsedUTF16Units: unchanged ? 0 : current.lastParsedRange.count)
    }

    /// Never offer parser category names as editable text. Membership and the
    /// source revision must also be checked by the consumer before applying.
    public nonisolated static func replacement(for edit: LanguageProviderRecoveryEdit) -> String? {
        MarkdownProvider.recoveryReplacement(for: edit.action)
    }
}
