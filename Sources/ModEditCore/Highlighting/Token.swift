import Foundation

/// What a piece of text *is*, independent of how it is drawn.
///
/// Formats classify text into kinds; `EditorTheme` decides fonts and colours.
/// Keeping the two apart makes rules testable without AppKit and makes
/// re-theming trivial.
public enum TokenKind: Sendable, Hashable, CaseIterable {
    case comment
    case tag
    case attributeName
    case string
    case command
    case math
    case argument
    case optionalArgument
    case heading
    case emphasis
    case strong
    case code
    case link
    case quote
    case listMarker
    case keyword
    case number
    case `operator`
}

/// A regular expression that classifies the text it matches.
///
/// Holds only a pattern string so it is `Sendable`; compilation happens in
/// `Tokenizer`, which reports invalid patterns by throwing (and the test suite
/// compiles every shipped rule, so a typo cannot silently disable highlighting).
public struct HighlightRule: Sendable {
    public let pattern: String
    public let kind: TokenKind

    public init(_ pattern: String, _ kind: TokenKind) {
        self.pattern = pattern
        self.kind = kind
    }
}

/// A classified range. Ranges are UTF-16 offsets (`NSRange`).
public struct Token: Equatable, Sendable {
    public init(range: NSRange, kind: TokenKind) { self.range = range; self.kind = kind }

    public let range: NSRange
    public let kind: TokenKind
}

/// Finds tokens by running a format's rules over (part of) a string.
///
/// Tokens are returned **in rule order**. Applying them in that order, later
/// rules overwrite earlier ones, which is the priority scheme documented on
/// `DocumentFormat.highlightRules`.
///
/// Local syntax uses ordered regular expressions. Formats can additionally
/// supply a `StatefulScanner` for constructs that cross line boundaries.
public struct Tokenizer {
    private struct CompiledRule {
        let regex: NSRegularExpression
        let kind: TokenKind
    }

    /// Multiline state at a line boundary.
    ///
    /// A full-document pass carries one `State` across line-aligned chunks, so
    /// a stateful scanner visits every character once instead of re-scanning
    /// the prefix for each chunk. A local dirty-line pass instead starts from
    /// the nearest entry in `Checkpoints`, so it only replays the text between
    /// that snapshot and the dirty lines.
    public struct State: Equatable, Sendable {
        /// UTF-16 offset up to which the state machine has consumed text.
        public fileprivate(set) var scanLocation = 0
        /// Scanner-specific state. `nil` until a scanner has run (or for a
        /// format whose scanner is `nil`).
        fileprivate var scannerState: (any ScannerState)?

        public init() {}

        public static func == (lhs: State, rhs: State) -> Bool {
            guard lhs.scanLocation == rhs.scanLocation else { return false }
            switch (lhs.scannerState, rhs.scannerState) {
            case (nil, nil):
                return true
            case let (lhs?, rhs?):
                return lhs.isEqual(to: rhs)
            default:
                return false
            }
        }

        /// Whether text after this boundary is scanned identically from both
        /// states. Offsets are deliberately ignored; see
        /// `ScannerState.isEquivalentForResumption(to:)`.
        public func isEquivalentForResumption(to other: State) -> Bool {
            switch (scannerState, other.scannerState) {
            case (nil, nil):
                return true
            case let (lhs?, rhs?):
                return lhs.isEquivalentForResumption(to: rhs)
            default:
                return false
            }
        }
    }

    /// A bounded cache of scanner snapshots at line boundaries.
    ///
    /// A snapshot is the complete `State` after consuming `[0, offset)`.
    /// Because stateful scanners are expected to be purely forward state
    /// machines, a local pass may resume from any snapshot at or before the
    /// dirty lines and produce exactly the same tokens as a scan from offset 0.
    ///
    /// Snapshots become invalid when characters change: an edit at `location`
    /// can alter the interpretation of every offset at or after it. Callers
    /// must call `invalidate(from:)` for each edit; `StorageHighlighter` does
    /// that from the text-storage delegate.
    public struct Checkpoints: Sendable {
        public init() {}

        public struct Entry: Sendable, Equatable {
            public let offset: Int
            public let state: State
        }

        /// Minimum UTF-16 distance between snapshots. This keeps the cache
        /// proportional to document size; in normal editing the nearest
        /// snapshot before a dirty line is one full-pass chunk away.
        public static let spacing = 32 * 1_024

        public private(set) var entries: [Entry] = []

        /// States from before an edit, moved to where their text now is.
        ///
        /// `entries` always describe the current text. When an edit replaces
        /// `[location, location + oldLength)`, entries after it are not wrong,
        /// they describe the document *as it was*. They are kept as anchors
        /// (offsets shifted by the edit's length change) so that, after the
        /// edited lines are re-scanned, the new state at an anchor can be
        /// compared with the state the same text had before. When the two are
        /// equivalent nothing after that point needs re-highlighting; when
        /// they differ (an opened fence, for example) the change has to be
        /// carried forward. An anchor's state holds stale offsets, so it is
        /// only ever compared with `isEquivalentForResumption(to:)` and never
        /// resumed from.
        public private(set) var anchors: [Entry] = []

        public var count: Int { entries.count }

        public var anchorOffsets: [Int] { anchors.map(\.offset) }

        public var offsets: [Int] { entries.map(\.offset) }

        /// The snapshot with the greatest offset at or before `location`, or
        /// `nil` when the caller has to start at the document start.
        public func state(atOrBefore location: Int) -> State? {
            // Upper-bound search: first entry whose offset is greater than
            // `location`; the entry before it is the one to reuse.
            var low = 0
            var high = entries.count
            while low < high {
                let middle = low + (high - low) / 2
                if entries[middle].offset <= location {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            guard low > 0 else { return nil }
            return entries[low - 1].state
        }

        /// Records a snapshot at a line-aligned `offset`.
        ///
        /// An existing snapshot at the same offset is replaced. Otherwise the
        /// snapshot is skipped when it is closer than `spacing` to either
        /// neighbour, which keeps the number of snapshots proportional to
        /// document size rather than to the number of edits.
        ///
        /// `force` bypasses the spacing rule. It is used for the snapshot at
        /// the end of the document: that one is the last stop for detecting
        /// that an edit's effect stopped propagating, so it must exist even
        /// for a document smaller than `spacing`.
        public mutating func record(_ state: State, at offset: Int, force: Bool = false) {
            guard offset >= 0 else { return }

            let index = insertionIndex(for: offset)
            if index < entries.count, entries[index].offset == offset {
                entries[index] = Entry(offset: offset, state: state)
                return
            }
            if !force {
                if index > 0, offset - entries[index - 1].offset < Self.spacing {
                    return
                }
                if index < entries.count, entries[index].offset - offset < Self.spacing {
                    return
                }
            }
            entries.insert(Entry(offset: offset, state: state), at: index)
        }

        /// Accounts for an edit that replaced `oldLength` characters at
        /// `location` with `newLength` characters.
        ///
        /// Entries before the edit stay valid. Entries inside the replaced
        /// text have no counterpart in the new text and are dropped. Entries
        /// after it become anchors at their shifted offsets.
        public mutating func noteEdit(location: Int, oldLength: Int, newLength: Int) {
            let oldEnd = location + oldLength
            let delta = newLength - oldLength

            var kept: [Entry] = []
            var moved: [Entry] = []
            for entry in entries {
                if entry.offset < location {
                    kept.append(entry)
                } else if entry.offset >= oldEnd {
                    moved.append(Entry(offset: entry.offset + delta, state: entry.state))
                }
            }
            entries = kept

            var shifted: [Entry] = []
            for anchor in anchors {
                if anchor.offset < location {
                    shifted.append(anchor)
                } else if anchor.offset >= oldEnd {
                    shifted.append(Entry(offset: anchor.offset + delta, state: anchor.state))
                }
            }
            // An entry and an anchor at the same offset describe the same
            // position; the entry is the more recent.
            let movedOffsets = Set(moved.map(\.offset))
            anchors = (shifted.filter { !movedOffsets.contains($0.offset) } + moved)
                .sorted { $0.offset < $1.offset }
        }

        /// The first anchor after `offset` that sits on a line boundary of
        /// `text`. Anchors that no longer do are discarded.
        public mutating func nextAnchor(after offset: Int, in text: NSString) -> Entry? {
            while let index = anchors.firstIndex(where: { $0.offset > offset }) {
                let anchor = anchors[index]
                if Self.isLineBoundary(anchor.offset, in: text) { return anchor }
                anchors.remove(at: index)
            }
            return nil
        }

        /// Forgets every anchor. Used when the whole document is about to be
        /// re-highlighted, so nothing remains to compare against.
        public mutating func removeAnchors() {
            anchors.removeAll(keepingCapacity: true)
        }

        /// Forgets anchors at or before `offset`: the text up to there has
        /// been re-scanned and its anchors are superseded.
        public mutating func discardAnchors(through offset: Int) {
            anchors.removeAll { $0.offset <= offset }
        }

        private static func isLineBoundary(_ offset: Int, in text: NSString) -> Bool {
            let length = text.length
            guard offset >= 0, offset <= length else { return false }
            if offset == 0 || offset == length { return true }
            let previous = text.character(at: offset - 1)
            guard previous == 0x0A || previous == 0x0D else { return false }
            // Not between the two halves of "\r\n".
            return !(previous == 0x0D && text.character(at: offset) == 0x0A)
        }

        /// Drops every snapshot at or after `location`. Text after an edit is
        /// either different or shifted, so those states can no longer be
        /// trusted.
        ///
        /// This variant does not know how the text moved, so anchors at or
        /// after `location` are dropped too. Use `noteEdit` to keep them.
        public mutating func invalidate(from location: Int) {
            let index = insertionIndex(for: location)
            if index < entries.count {
                entries.removeSubrange(index...)
            }
            anchors.removeAll { $0.offset >= location }
        }

        public mutating func removeAll() {
            entries.removeAll(keepingCapacity: true)
            anchors.removeAll(keepingCapacity: true)
        }

        /// First index whose entry offset is at least `offset`.
        private func insertionIndex(for offset: Int) -> Int {
            var low = 0
            var high = entries.count
            while low < high {
                let middle = low + (high - low) / 2
                if entries[middle].offset < offset {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            return low
        }
    }

    private let rules: [CompiledRule]
    /// Optional scan around the regex rules for multiline constructs.
    private let scanner: AnyStatefulScanner?

    /// - Parameters:
    ///   - rules: Local regex rules, lowest priority first.
    ///   - scanner: State machine for constructs that cross line boundaries.
    /// - Throws: if any rule's pattern is not a valid regular expression.
    public init(rules: [HighlightRule], scanner: (any StatefulScanner)? = nil) throws {
        self.scanner = scanner?.erased()
        self.rules = try rules.map {
            CompiledRule(
                regex: try NSRegularExpression(pattern: $0.pattern, options: [.anchorsMatchLines]),
                kind: $0.kind)
        }
    }

    /// Tokens whose matches lie within `range` of `text`.
    ///
    /// `range` should start and end on line boundaries so `^` and `$` behave.
    public func tokens(in text: String, range: NSRange) -> [Token] {
        tokens(in: text as NSString, range: range)
    }

    /// NSString overload used by the editor. `NSTextStorage.mutableString` can
    /// be passed directly, so a highlight pass never copies the whole document.
    public func tokens(in text: NSString, range: NSRange) -> [Token] {
        var state = State()
        return tokens(in: text, range: range, state: &state)
    }

    /// Tokens for one line-aligned chunk of a full-document pass.
    ///
    /// `state` must describe the text immediately before `range` and is
    /// advanced to its end. Pass a fresh `State()` for the first chunk, or for
    /// a local pass that recovers state from the document start.
    public func tokens(in text: NSString, range: NSRange, state: inout State) -> [Token] {
        let documentRange = NSRange(location: 0, length: text.length)
        let requested = NSIntersectionRange(range, documentRange)
        guard requested.location != NSNotFound else { return [] }

        let scanned: ScannedTokens
        if let scanner {
            scanned = scanner.tokens(in: text,
                                     from: state.scanLocation,
                                     clippedTo: requested,
                                     state: &state.scannerState)
        } else {
            scanned = ScannedTokens()
        }
        var result: [Token] = scanned.leading

        // Regexes run over only the requested lines. The substring is the only
        // copy a local pass makes, and it is proportional to the dirty range,
        // not to the document.
        if requested.length > 0 {
            let local = text.substring(with: requested)
            let localRange = NSRange(location: 0, length: (local as NSString).length)
            for rule in rules {
                rule.regex.enumerateMatches(in: local, options: [], range: localRange) { match, _, _ in
                    guard let match, match.range.length > 0 else { return }
                    let range = NSRange(location: match.range.location + requested.location,
                                        length: match.range.length)
                    if let scope = scanned.ruleScope,
                       !scope.contains(where: { NSLocationInRange(range.location, $0) }) {
                        return
                    }
                    result.append(Token(range: range, kind: rule.kind))
                }
            }
        }

        // Opaque constructs (Markdown fences, HTML comments) win over the
        // regex rules by being applied last.
        result.append(contentsOf: scanned.trailing)

        // The state machine has consumed every character in `requested`. The
        // full-document pass splits on line boundaries, so the next chunk
        // starts exactly here.
        state.scanLocation = NSMaxRange(requested)
        return result
    }

    /// Tokens for a local dirty-line pass that can reuse cached state.
    ///
    /// `state` normally comes from `checkpoints.state(atOrBefore:)`, or is a
    /// fresh `State()` when no snapshot exists. The resulting state is recorded
    /// so a later pass after these lines does not have to replay the prefix.
    public func tokens(in text: NSString,
                range: NSRange,
                state: inout State,
                checkpoints: inout Checkpoints) -> [Token] {
        let tokens = tokens(in: text, range: range, state: &state)
        checkpoints.record(state, at: state.scanLocation)
        return tokens
    }
}

// MARK: - Carrying an edit forward

extension Tokenizer {
    /// Whether this tokenizer has multiline state. Without a scanner an edit
    /// can only change the lines it touches.
    public var isStateful: Bool { scanner != nil }

    /// How far a single propagation step may re-scan before it hands control
    /// back, in UTF-16 units. Keeps one step to a few milliseconds.
    public static let propagationChunk = 32 * 1_024

    public enum PropagationOutcome: Sendable, Equatable {
        /// The state at an anchor matched the pre-edit state: nothing after
        /// that point changed.
        case converged
        /// The scan reached the end of the document.
        case reachedEnd
        /// The budget ran out; call again with the advanced `state`.
        case budgetExhausted
    }

    /// Advances `state` to `end` running only the scanner.
    ///
    /// No regular expressions run and no tokens are produced, which makes this
    /// cheap enough to answer "would the state at this line boundary change?"
    /// before deciding whether anything has to be re-highlighted.
    public func advance(in text: NSString, to end: Int, state: inout State) {
        let end = min(end, text.length)
        guard end > state.scanLocation else { return }
        if let scanner {
            // An empty requested range makes the scanner consume
            // `[scanLocation, end)` without emitting any token.
            _ = scanner.tokens(in: text,
                               from: state.scanLocation,
                               clippedTo: NSRange(location: end, length: 0),
                               state: &state.scannerState)
        }
        state.scanLocation = end
    }

    /// Carries an edit's effect forward from `state.scanLocation` until the
    /// scanner state matches what the same text had before the edit.
    ///
    /// The lines up to the next anchor are always re-highlighted: the old and
    /// new states may differ in between even when they agree at the anchor
    /// (a fence opened and closed again). Only once the new state at an
    /// anchor is equivalent to the old one is everything after it known to be
    /// unchanged.
    ///
    /// - Parameters:
    ///   - state: The state at a line boundary just after re-scanned text.
    ///   - anchorsAfter: Only anchors after this offset may end the
    ///     propagation. Anchors before it describe text whose highlighting is
    ///     itself not yet known to be current.
    ///   - budget: Maximum UTF-16 units to re-highlight in this call.
    ///   - emit: Receives the tokens of each re-scanned, line-aligned range.
    public func propagate(in text: NSString,
                   state: inout State,
                   anchorsAfter: Int,
                   checkpoints: inout Checkpoints,
                   budget: Int,
                   emit: ([Token], NSRange) -> Void) -> PropagationOutcome {
        var remaining = budget
        let length = text.length

        while true {
            let origin = state.scanLocation
            let anchor = checkpoints.nextAnchor(after: max(origin - 1, anchorsAfter), in: text)
            let target = anchor?.offset ?? length

            while state.scanLocation < target {
                guard remaining > 0 else { return .budgetExhausted }
                let start = state.scanLocation
                var end = min(start + min(Self.propagationChunk, remaining), target)
                if end < target {
                    let line = text.lineRange(for: NSRange(location: end, length: 0))
                    end = min(max(NSMaxRange(line), end), target)
                }
                let range = NSRange(location: start, length: end - start)
                let tokens = self.tokens(in: text, range: range, state: &state)
                emit(tokens, range)
                remaining -= range.length
            }

            guard let anchor else {
                checkpoints.record(state, at: length, force: true)
                return .reachedEnd
            }
            checkpoints.record(state, at: anchor.offset, force: anchor.offset == length)
            checkpoints.discardAnchors(through: anchor.offset)
            if state.isEquivalentForResumption(to: anchor.state) {
                return .converged
            }
            if state.scanLocation >= length { return .reachedEnd }
        }
    }
}
