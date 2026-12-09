import ModEditCore
import AppKit

/// Applies a format's highlighting to an `NSTextStorage`.
///
/// Create one per format and keep it: construction compiles every regular
/// expression, which is far too expensive to repeat on each keystroke (the
/// previous design rebuilt all rules for every highlight pass).
@MainActor
final class StorageHighlighter {
    private let tokenizer: Tokenizer
    private let theme: EditorTheme
    /// Attribute dictionaries are immutable and reused for every token. Creating
    /// them per token made a full pass over a token-dense document allocate
    /// hundreds of thousands of dictionaries.
    private let attributesByKind: [TokenKind: [NSAttributedString.Key: Any]]

    /// Line-aligned scanner snapshots from previous passes. A dirty-line pass
    /// resumes from the nearest one instead of replaying Markdown fence/HTML
    /// state from offset 0.
    private var checkpoints = Tokenizer.Checkpoints()

    /// UTF-16 offset at which the most recent local pass started scanning.
    /// Normally this is the checkpoint before the dirty lines; `0` means no
    /// checkpoint was available. Internal so tests and the benchmark can show
    /// that checkpoints are actually reused.
    private(set) var lastRecoveryStart = 0

    /// Where re-highlighting still has to be carried forward after a local
    /// pass, or `nil` when everything after the last edit is known to be
    /// current.
    ///
    /// A local pass re-colours only the dirty lines. That is enough unless the
    /// edit changed multiline state (typing a fence opener, closing an HTML
    /// comment), in which case every line up to the point where the state
    /// matches its previous value is stale. Call `propagate(in:)` after
    /// `apply(to:in:)` to finish the job; see `Tokenizer.propagate`.
    private(set) var unverifiedFrom: Int?

    /// The furthest end of any dirty lines whose effect has not been carried
    /// forward yet. Convergence is only trusted at an anchor beyond it: an
    /// anchor between an earlier unfinished edit and a later one would
    /// vouch for text that the later edit changed.
    private var pendingEnd: Int?

    /// UTF-16 units re-highlighted by the most recent `propagate` call beyond
    /// the dirty lines. Zero means the edit's effect stopped at the dirty
    /// lines. Internal for tests and benchmarks.
    private(set) var lastPropagationLength = 0

    /// Scanner state at `unverifiedFrom` and the anchor floor for the next
    /// propagation step. Valid only until the next edit.
    private var tail: (state: Tokenizer.State, anchorFloor: Int,
                        dirtyEnd: (offset: Int, state: Tokenizer.State)?)?

    /// Upper bound on snapshots recorded for verified dirty-line ends (on top
    /// of the ones spaced through the document), so a long session cannot
    /// grow the cache without limit.
    private static let maxEditSnapshots = 4_096

    /// Number of cached scanner snapshots. Internal for tests and benchmarks.
    var checkpointCount: Int { checkpoints.count }

    /// Cached snapshot offsets in ascending order. Internal for tests.
    var checkpointOffsets: [Int] { checkpoints.offsets }

    /// Offsets of pre-edit snapshots still waiting to be compared against.
    /// Internal for tests.
    var anchorOffsets: [Int] { checkpoints.anchorOffsets }

    /// - Throws: if a rule's pattern is invalid.
    init(rules: [HighlightRule],
         scanner: (any StatefulScanner)? = nil,
         theme: EditorTheme) throws {
        self.tokenizer = try Tokenizer(rules: rules, scanner: scanner)
        self.theme = theme
        var attributes: [TokenKind: [NSAttributedString.Key: Any]] = [:]
        for kind in TokenKind.allCases {
            attributes[kind] = theme.attributes(for: kind)
        }
        self.attributesByKind = attributes
    }

    /// Re-highlights the whole lines touched by `requested`.
    ///
    /// The range is clamped to the storage, so a stale range can never raise
    /// `NSRangeException`. Only attributes are modified, never characters, so
    /// this does not register undo actions or alter the text.
    ///
    /// The scanner resumes from the nearest checkpoint at or before the dirty
    /// lines. The text-storage delegate invalidates checkpoints at and after
    /// every character edit, so a resumed state always describes the current
    /// document prefix.
    func apply(to storage: NSTextStorage, in requested: NSRange) {
        let length = storage.length
        guard length > 0 else { return }

        let location = min(max(requested.location, 0), length)
        let end = min(max(NSMaxRange(requested), location), length)

        // `storage.mutableString` exposes the backing characters. Asking for
        // `storage.string` would materialise a complete String copy on every
        // debounced pass, which is unacceptable for large documents.
        let text = storage.mutableString
        let lines = text.lineRange(for: NSRange(location: location, length: end - location))
        var state = checkpoints.state(atOrBefore: lines.location) ?? Tokenizer.State()
        lastRecoveryStart = state.scanLocation

        guard tokenizer.isStateful else {
            let tokens = tokenizer.tokens(in: text, range: lines, state: &state,
                                          checkpoints: &checkpoints)
            apply(tokens, to: storage, in: lines)
            return
        }

        // No snapshot is recorded here: the lines after these are not yet
        // known to match the state this pass ends in, and a snapshot recorded
        // now would later be mistaken for a verified one. `propagate` records
        // snapshots as it verifies.
        let tokens = tokenizer.tokens(in: text, range: lines, state: &state)
        apply(tokens, to: storage, in: lines)

        // Everything from the end of these lines is unverified, and so is
        // everything from an earlier unfinished propagation.
        let previousFrontier = unverifiedFrom
        let previousPendingEnd = pendingEnd
        let dirtyEnd = (offset: state.scanLocation, state: state)
        var origin = dirtyEnd.offset
        var resumedEarlier = false
        if let frontier = previousFrontier, frontier < lines.location {
            // Earlier lines were never brought up to date; resume there.
            var earlier = checkpoints.state(atOrBefore: frontier) ?? Tokenizer.State()
            tokenizer.advance(in: text, to: frontier, state: &earlier)
            state = earlier
            origin = frontier
            resumedEarlier = true
        }
        unverifiedFrom = origin
        pendingEnd = max(previousPendingEnd ?? 0, dirtyEnd.offset)
        // Anchors usable to stop at: not before the end of these dirty lines,
        // nor at or before an unfinished earlier frontier or earlier dirty
        // lines (their text is not known to be current). With nothing
        // pending, an anchor exactly at the end of the dirty lines counts.
        let floor = max(dirtyEnd.offset - 1, previousFrontier ?? -1, previousPendingEnd ?? -1)
        tail = (state, floor, resumedEarlier ? nil : dirtyEnd)
    }

    /// Carries the effect of the last local pass past the dirty lines.
    ///
    /// Re-highlights following lines until the scanner state matches what the
    /// same text had before the edit, then stops. Typing in ordinary prose
    /// converges immediately (a scanner-only look-ahead, no regular
    /// expressions); opening a fence runs until the fence closes or the
    /// document ends.
    ///
    /// - Parameter budget: UTF-16 units to re-highlight in this call.
    /// - Returns: `true` when the budget ran out and the call should be
    ///   repeated, `false` when the document is up to date.
    @discardableResult
    func propagate(in storage: NSTextStorage, budget: Int = Tokenizer.propagationChunk) -> Bool {
        guard unverifiedFrom != nil, let tail else { return false }
        let text = storage.mutableString
        var state = tail.state
        var rehighlighted = 0
        let outcome = tokenizer.propagate(in: text,
                                          state: &state,
                                          anchorsAfter: tail.anchorFloor,
                                          checkpoints: &checkpoints,
                                          budget: budget) { tokens, range in
            rehighlighted += range.length
            apply(tokens, to: storage, in: range)
        }
        lastPropagationLength = rehighlighted
        switch outcome {
        case .converged, .reachedEnd:
            // The lines after the edit are now known to match this state, so
            // it is a trustworthy snapshot: the next edit on or near this
            // line can then compare against it and stop at once.
            if let dirtyEnd = tail.dirtyEnd, checkpoints.count < Self.maxEditSnapshots {
                checkpoints.record(dirtyEnd.state, at: dirtyEnd.offset, force: true)
            }
            unverifiedFrom = nil
            pendingEnd = nil
            self.tail = nil
            return false
        case .budgetExhausted:
            unverifiedFrom = state.scanLocation
            self.tail = (state, tail.anchorFloor, tail.dirtyEnd)
            return true
        }
    }

    /// Re-highlights one line-aligned chunk of a full-document pass.
    ///
    /// `state` carries Markdown fence and HTML tag/comment state between
    /// chunks. Splitting on line boundaries and advancing one `state` in order
    /// makes the pass O(document); applying each chunk independently would
    /// re-scan the document prefix for every chunk. The state at the end of
    /// each chunk is also cached as a checkpoint for later local passes.
    func apply(to storage: NSTextStorage,
               in requested: NSRange,
               state: inout Tokenizer.State) {
        let length = storage.length
        guard length > 0 else { return }

        let location = min(max(requested.location, 0), length)
        let end = min(max(NSMaxRange(requested), location), length)
        guard end > location else { return }

        let text = storage.mutableString
        let lines = text.lineRange(for: NSRange(location: location, length: end - location))
        let tokens = tokenizer.tokens(in: text, range: lines, state: &state)
        // The snapshot at the end of the document is always kept: it is where
        // an edit's effect is last checked for convergence.
        checkpoints.record(state, at: state.scanLocation,
                           force: state.scanLocation >= length)
        apply(tokens, to: storage, in: lines)
    }

    /// Records a character edit. Call this for every edit, before the next
    /// local pass; `StorageHighlighter`'s owner does that from the
    /// text-storage delegate.
    ///
    /// Snapshots before the edit stay valid. Snapshots after it are kept as
    /// anchors at their shifted offsets, so `propagate` can tell when the
    /// edit stopped mattering.
    func noteEdit(editedRange: NSRange, changeInLength delta: Int) {
        let oldLength = editedRange.length - delta
        checkpoints.noteEdit(location: editedRange.location,
                             oldLength: oldLength,
                             newLength: editedRange.length)
        tail = nil
        let oldEnd = editedRange.location + oldLength
        func moved(_ offset: Int) -> Int {
            if offset >= oldEnd { return offset + delta }
            return offset > editedRange.location ? editedRange.location : offset
        }
        unverifiedFrom = unverifiedFrom.map(moved)
        pendingEnd = pendingEnd.map(moved)
    }

    /// Invalidates snapshots at and after an edit whose extent is not known.
    func invalidateCheckpoints(from location: Int) {
        checkpoints.invalidate(from: location)
        tail = nil
        if let frontier = unverifiedFrom, frontier > location {
            unverifiedFrom = location
        }
        if let end = pendingEnd, end > location {
            pendingEnd = location
        }
    }

    /// Forgets any unfinished carry-forward. For when the whole document is
    /// about to be (or has just been) re-highlighted from the start, which
    /// supersedes it. Snapshots of the current text stay valid.
    func resetPropagation() {
        unverifiedFrom = nil
        pendingEnd = nil
        tail = nil
        checkpoints.removeAnchors()
    }

    /// Invalidates every snapshot, for a complete text replacement.
    func invalidateCheckpoints() {
        checkpoints.removeAll()
        unverifiedFrom = nil
        pendingEnd = nil
        tail = nil
    }

    private func apply(_ tokens: [Token], to storage: NSTextStorage, in lines: NSRange) {
        storage.beginEditing()
        storage.setAttributes(theme.baseAttributes, range: lines)
        for token in tokens {
            guard let attributes = attributesByKind[token.kind] else { continue }
            storage.addAttributes(attributes, range: token.range)
        }
        storage.endEditing()
    }
}
