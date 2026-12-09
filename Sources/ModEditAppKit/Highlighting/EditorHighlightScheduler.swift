import ModEditCore
import AppKit

/// Owns the source-mode work queued against one text view. A mode or format
/// switch must cancel that work before a new owner paints the same storage.
@MainActor
final class EditorHighlightScheduler {
    private let model: EditorModel
    weak var textView: NSTextView?
    var synchronizedGeneration: UInt64 = 0

    init(model: EditorModel) { self.model = model }

    deinit {
        highlightTask?.cancel()
        tailTask?.cancel()
        fullPassTask?.cancel()
    }

    func cancel() {
        highlightTask?.cancel()
        tailTask?.cancel()
        fullPassTask?.cancel()
        fullPassRun += 1
        fullPassActive = false
        fullPassFormatID = nil
        dirty = DirtyRange()
    }

    private var providerHighlightRevision: UInt64?
    private var metadataHighlightRevision: UInt64?
    private var metadataColorExtent: Int?

    /// Child colors are display-only. Clearing this bounded prefix restores
    /// the host's checkpointed styling without re-highlighting the document.
    private func clearMetadataColors() {
        guard let textView, !textView.hasMarkedText(), let layout = textView.layoutManager,
              let extent = metadataColorExtent else { return }
        let length = min(extent, textView.textStorage?.length ?? 0)
        if length > 0 { layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: length)) }
        metadataColorExtent = nil
    }

    private func applyMetadataColors() {
        guard let textView, !textView.hasMarkedText(), let storage = textView.textStorage,
              let layout = textView.layoutManager else { return }
        guard model.format.id == "markdown", let analysis = model.languageAnalysis,
              analysis.languageID == "markdown", analysis.revision.rawValue == model.textRevision,
              analysis.revision.rawValue == model.documentTextGeneration else {
            clearMetadataColors(); metadataHighlightRevision = nil; return
        }
        guard metadataHighlightRevision != model.textRevision else { return }
        clearMetadataColors()
        let colors = Dictionary(uniqueKeysWithValues: TokenKind.allCases.map {
            (String(describing: $0), model.preferences.theme.color(for: $0))
        })
        for token in analysis.tokens where token.modifiers.contains("embedded.yaml-metadata") {
            guard token.range.location >= 0, token.range.length > 0,
                  token.range.upperBound <= storage.length, let color = colors[token.classification] else { continue }
            layout.addTemporaryAttribute(.foregroundColor, value: color,
                forCharacterRange: NSRange(location: token.range.location, length: token.range.length))
            metadataColorExtent = max(metadataColorExtent ?? 0, token.range.upperBound)
        }
        metadataHighlightRevision = model.textRevision
    }

    func invalidateTheme() {
        providerHighlightRevision = nil
        metadataHighlightRevision = nil
        clearMetadataColors()
        highlighter = nil
        highlighterFormatID = nil
    }

    func invalidateText() {
        providerHighlightRevision = nil
        metadataHighlightRevision = nil
        clearMetadataColors()
        dirty = DirtyRange()
        highlighter?.invalidateCheckpoints()
    }

    func noteEdit(_ range: NSRange, delta: Int) {
        if let extent = metadataColorExtent { metadataColorExtent = max(extent, extent + delta) }
        metadataHighlightRevision = nil
        // didProcessEditing runs before NSLayoutManager has consumed the edit.
        // Touching its temporary attributes here can address the old glyph
        // ranges against the new, shorter storage. Let TextKit finish first.
        if model.format.id == "markdown" || metadataColorExtent != nil {
            Task { @MainActor [weak self] in self?.applyProviderHighlighting() }
        }
        highlighter?.noteEdit(editedRange: range, changeInLength: delta)
    }

    func schedule(_ range: NSRange, delta: Int) {
        dirty.record(edited: range, delta: delta)
        scheduleHighlight()
    }

    private static let debounce: Duration = .milliseconds(80)
    private static let chunkSize = 50_000
    /// Highlighter cache: compiling the regular expressions is expensive,
    /// so build once per format instead of once per pass.
    private var highlighter: StorageHighlighter?
    private var highlighterFormatID: String?

    /// Format for which a whole-document pass was last started.
    private(set) var fullPassFormatID: String?

    private var dirty = DirtyRange()
    private var highlightTask: Task<Void, Never>?
    /// Carries a multiline-state change (an opened fence, an unclosed
    /// comment) past the dirty lines in small steps; see
    /// `StorageHighlighter.propagate`.
    private var tailTask: Task<Void, Never>?
    /// Identifies the current whole-document pass. While one is running it
    /// will recolour everything, so tail propagation stays out of its way.
    private var fullPassRun = 0
    private var fullPassActive = false
    private var fullPassTask: Task<Void, Never>?
    private func scheduleHighlight() {
        highlightTask?.cancel()
        tailTask?.cancel()
        highlightTask = Task { [weak self] in
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled else { return }
            self?.flushDirtyRange()
        }
    }

    private func flushDirtyRange() {
        guard let textView, let storage = textView.textStorage else { return }
        // Rewriting attributes while an input method is composing (Japanese,
        // Chinese, Korean...) would wipe the marked-text styling. Wait.
        if textView.hasMarkedText() {
            scheduleHighlight()
            return
        }
        guard let range = dirty.take(clampedTo: storage.length),
              let highlighter = currentHighlighter() else { return }
        highlighter.apply(to: storage, in: range)
        continueHighlighting(highlighter)
    }

    /// Finishes what a local pass cannot: if the edit changed multiline
    /// state, the lines after it are re-highlighted until the state matches
    /// its previous value. The first step runs now; the rest, if any, in
    /// short slices so typing stays responsive. A new edit cancels the
    /// slices and the next local pass picks up where they stopped.
    private func continueHighlighting(_ highlighter: StorageHighlighter) {
        tailTask?.cancel()
        guard !fullPassActive, let storage = textView?.textStorage,
              highlighter.propagate(in: storage) else { return }
        let generation = synchronizedGeneration
        tailTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1))
                guard !Task.isCancelled,
                      let self,
                      generation == self.synchronizedGeneration,
                      !self.fullPassActive,
                      let textView = self.textView,
                      !textView.hasMarkedText(),
                      let storage = textView.textStorage,
                      let highlighter = self.currentHighlighter() else { return }
                if !highlighter.propagate(in: storage) { return }
            }
        }
    }

    func currentHighlighter() -> StorageHighlighter? {
        let format = model.format
        guard !format.usesProviderHighlighting else { return nil }
        if highlighterFormatID != format.id {
            highlighterFormatID = format.id
            do {
                highlighter = try StorageHighlighter(rules: format.highlightRules,
                                                     scanner: format.scanner,
                                                     theme: model.preferences.theme)
            } catch {
                highlighter = nil
                assertionFailure("Invalid highlight rule in format \(format.id): \(error)")
            }
        }
        return highlighter
    }

    /// Provider colors are applied only to the matching source revision and
    /// never during marked-text composition. No grammar is copied into the UI.
    func applyProviderHighlighting() {
        if !model.format.usesProviderHighlighting { applyMetadataColors(); return }
        clearMetadataColors()
        metadataHighlightRevision = nil
        guard model.format.usesProviderHighlighting,
              let textView, !textView.hasMarkedText(), let storage = textView.textStorage,
              let analysis = model.languageAnalysis,
              analysis.languageID == model.format.id,
              analysis.revision.rawValue == model.textRevision,
              analysis.revision.rawValue == model.documentTextGeneration,
              providerHighlightRevision != model.textRevision else { return }
        let theme = model.preferences.theme
        let attributes = Dictionary(uniqueKeysWithValues: TokenKind.allCases.map {
            (String(describing: $0), theme.attributes(for: $0))
        })
        storage.beginEditing()
        storage.setAttributes(theme.baseAttributes, range: NSRange(location: 0, length: storage.length))
        for token in analysis.tokens {
            guard token.range.location >= 0, token.range.length > 0,
                  token.range.location <= storage.length,
                  token.range.length <= storage.length - token.range.location,
                  let style = attributes[token.classification] else { continue }
            storage.addAttributes(style,
                range: NSRange(location: token.range.location, length: token.range.length))
        }
        storage.endEditing()
        providerHighlightRevision = model.textRevision
    }

    /// Highlights the document in line-aligned chunks, yielding between
    /// them so the UI stays responsive.
    ///
    /// Chunks share one `Tokenizer.State`, so a full pass visits every
    /// character once instead of re-scanning the document prefix per chunk.
    /// Re-reading the storage length every iteration prevents an edit made
    /// during the pass from producing an out-of-range request; if an edit
    /// did change the text, the carried state is stale, so the pass
    /// restarts from the beginning.
    func highlightWholeDocument() {
        if model.format.usesProviderHighlighting {
            cancel()
            fullPassFormatID = model.format.id
            providerHighlightRevision = nil
            applyProviderHighlighting()
            return
        }
        // A full pass covers every queued dirty range, including one left by
        // the previous format. No old task should repaint its colours later.
        cancel()
        fullPassFormatID = model.format.id
        let run = fullPassRun
        fullPassActive = true
        currentHighlighter()?.resetPropagation()
        fullPassTask = Task { [weak self] in
            // The flag belongs to the most recent pass only: a cancelled
            // pass exits later than its replacement starts.
            defer {
                Task { @MainActor [weak self] in
                    guard let self, self.fullPassRun == run else { return }
                    self.fullPassActive = false
                }
            }
            var start = 0
            var state = Tokenizer.State()
            var generation = self?.synchronizedGeneration

            while !Task.isCancelled {
                guard let self,
                      let storage = self.textView?.textStorage,
                      let highlighter = self.currentHighlighter() else { return }

                // TextKit owns the attributes of marked text until the input
                // method commits. This applies to full passes as well as edits.
                if self.textView?.hasMarkedText() == true {
                    try? await Task.sleep(for: Self.debounce)
                    continue
                }
                if generation != self.synchronizedGeneration {
                    start = 0
                    state = Tokenizer.State()
                    generation = self.synchronizedGeneration
                    // Everything is about to be recoloured from the start.
                    highlighter.resetPropagation()
                }

                let length = storage.length
                guard start < length else {
                    // Every line is now current.
                    highlighter.resetPropagation()
                    return
                }

                let text = storage.mutableString
                let tentativeEnd = min(start + Self.chunkSize, length)
                let lineRange = text.lineRange(
                    for: NSRange(location: start, length: tentativeEnd - start))
                let end = min(NSMaxRange(lineRange), length)
                guard end > start else { return }

                highlighter.apply(to: storage,
                                  in: NSRange(location: start, length: end - start),
                                  state: &state)
                start = end
                await Task.yield()
            }
        }
    }
}
