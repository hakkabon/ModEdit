import Foundation

/// The persisted document state: text, encoding, line index and format.
///
/// ## Why this type is not an `NSDocument`
///
/// `NSDocument` owns the window, save panels, undo integration and the *actual*
/// write to disk. This type owns only the mutable text buffer. Keeping the two
/// apart means the buffer can stay a small, lock-protected, `Sendable` value
/// store that is safe to snapshot from the background thread `NSDocument` uses
/// for saving, while all AppKit state stays on the main actor in
/// `ModEditDocument`.
///
/// ## Locking invariant
///
/// Every field below is read and written while `lock` is held. A snapshot (text,
/// encoding, BOM and generation) is therefore captured atomically: the encoded
/// bytes can never pair older text with a newer generation, or vice versa.
///
/// Observers are always invoked *after* the lock is released. This avoids
/// re-entrancy and lets an observer publish UI state or schedule main-actor work
/// without deadlocking.
/// Format and catalogue are injected Sendable values; persistence does not
/// depend on a platform's format/presentation protocols.
public final class EditorTextDocument<Format: Sendable, Catalog: Sendable>: @unchecked Sendable {

    /// A consistent copy of the current document state.
    public struct Content: Sendable {
        public var text: String
        public var encoding: String.Encoding
        public var byteOrderMark: TextIO.ByteOrderMark?
        public var format: Format

        public var hasUTF8BOM: Bool { byteOrderMark == .utf8 }
    }

    /// An immutable copy of exactly what must be written to disk.
    ///
    /// `generation` identifies the edit state the text was taken from. A save
    /// completion records this value, so a write that was overtaken by newer
    /// edits cannot mark those edits clean.
    public struct Snapshot: Sendable {
        public let text: String
        public let encoding: String.Encoding
        public let byteOrderMark: TextIO.ByteOrderMark?
        public let generation: UInt64

        public var hasUTF8BOM: Bool { byteOrderMark == .utf8 }
    }

    private let lock = NSLock()
    /// The formats this document may use. Injected so tests (and future
    /// user-defined formats) do not have to mutate a global singleton.
    public let registry: Catalog
    private var textStorage: UTF16TextBuffer
    /// Immutable materialization shared by all readers of the current revision.
    /// Invalidated under the same lock as edits; retained save snapshots stay valid.
    private var cachedText: String? = ""
    private var encoding: String.Encoding
    private var byteOrderMark: TextIO.ByteOrderMark?
    private var format: Format
    private var generation: UInt64 = 0
    private var savedGeneration: UInt64 = 0
    private var saveObserver: (@Sendable (UInt64) -> Void)?
    private var externalChangeObserver: (@Sendable (UInt64) -> Void)?

    /// A thread-safe copy of the current content.
    public var content: Content {
        lock.withLock {
            Content(text: materializedText(), encoding: encoding,
                    byteOrderMark: byteOrderMark, format: format)
        }
    }

    public var text: String { lock.withLock { materializedText() } }
    /// UTF-16 length without materialising the text.
    public var textLength: Int { lock.withLock { textStorage.length } }

    /// A text snapshot only if the document is within `limit` UTF-16 units.
    ///
    /// The length check and the copy happen under the same lock, so a preview
    /// can never observe a short document and then copy a grown one. Returning
    /// `nil` lets the caller skip a whole-document copy for very large files.
    public func textSnapshot(upTo limit: Int) -> String? {
        lock.withLock {
            guard textStorage.length <= limit else { return nil }
            return materializedText()
        }
    }
    /// Copies a bounded UTF-16 window without flattening the rest of the rope.
    /// Like replaceText, the caller must supply a range within this revision.
    public func text(in range: NSRange) -> String {
        lock.withLock { textStorage.string(in: range) }
    }

    /// Capture line numbers and bounded excerpts under the same buffer lock.
    public func diagnosticExcerpt(in range: NSRange, tabWidth: Int = 4) -> DiagnosticSourceExcerpt {
        lock.withLock { DiagnosticSourceExcerpt(buffer: textStorage, range: range, tabWidth: tabWidth) }
    }

    /// Refuse to excerpt source ranges from analysis of an older revision.
    public func diagnosticExcerpt(in range: NSRange, tabWidth: Int = 4,
                                  ifGeneration expected: UInt64) -> DiagnosticSourceExcerpt? {
        lock.withLock {
            guard generation == expected else { return nil }
            return DiagnosticSourceExcerpt(buffer: textStorage, range: range, tabWidth: tabWidth)
        }
    }

    /// Only call while holding lock. Whole-document consumers still pay O(n)
    /// once after an edit, but preview, saving and analysis share that result.
    private func materializedText() -> String {
        if let cachedText { return cachedText }
        let text = textStorage.string()
        cachedText = text
        return text
    }

    public var textGeneration: UInt64 { lock.withLock { generation } }
    public var isDirty: Bool { lock.withLock { generation != savedGeneration } }
    public var currentFormat: Format { lock.withLock { format } }

    /// Number of logical lines, at least one.
    public var numberOfLines: Int { lock.withLock { textStorage.lineCount } }

    /// One-based line and column for a UTF-16 offset, clamped to the document.
    public func lineAndColumn(at location: Int) -> (line: Int, column: Int) {
        lock.withLock {
            textStorage.lineAndColumn(at: location)
        }
    }

    /// UTF-16 offset at the start of a one-based line, clamped to the last line.
    public func lineStart(atLine line: Int) -> Int {
        lock.withLock {
            textStorage.lineStart(atLine: line)
        }
    }

    /// Whether `location` is the start of a logical line.
    public func isLineStart(at location: Int) -> Bool {
        lock.withLock {
            guard location >= 0, location <= textStorage.length else { return false }
            return textStorage.isLineStart(at: location)
        }
    }

    /// A new, empty document using `registry`'s fallback format.
    public init(registry: Catalog, format: Format) {
        self.registry = registry
        textStorage = UTF16TextBuffer()
        encoding = .utf8
        byteOrderMark = nil
        self.format = format
    }

    /// Atomically captures the text, encoding, BOM and edit generation.
    ///
    /// This is the only method that should be used to produce bytes for saving.
    /// Reading `content` and `textGeneration` separately would allow an edit
    /// between the two reads to make the snapshot internally inconsistent.
    public func snapshot() -> Snapshot {
        lock.withLock {
            Snapshot(text: materializedText(),
                     encoding: encoding,
                     byteOrderMark: byteOrderMark,
                     generation: generation)
        }
    }

    // MARK: Loading and mutation

    /// Replaces the entire buffer after a decode and marks it saved.
    ///
    /// Used when opening a file and by Revert. Notifies external observers so an
    /// existing text view can pull in the new contents.
    public func load(_ decoded: TextIO.Decoded, format newFormat: Format) {
        let result = lock.withLock { () -> (observer: (@Sendable (UInt64) -> Void)?, generation: UInt64) in
            textStorage = UTF16TextBuffer(decoded.text)
            cachedText = decoded.text
            encoding = decoded.encoding
            byteOrderMark = decoded.byteOrderMark
            format = newFormat
            generation &+= 1
            savedGeneration = generation
            return (externalChangeObserver, generation)
        }
        result.observer?(result.generation)
    }

    @discardableResult
    public func replaceText(in range: NSRange, with replacement: String) -> UInt64 {
        lock.withLock {
            textStorage.replace(in: range, with: replacement)
            cachedText = nil
            generation &+= 1
            return generation
        }
    }

    /// Compare-and-edit for native clients that can receive an external reload
    /// while a UI edit is queued. A stale range must never touch newer storage.
    public func replaceText(in range: NSRange, with replacement: String,
                            ifGeneration expected: UInt64) -> UInt64? {
        lock.withLock {
            guard generation == expected else { return nil }
            textStorage.replace(in: range, with: replacement)
            cachedText = nil
            generation &+= 1
            return generation
        }
    }

    /// Replaces the whole text programmatically (tests and external reloads).
    public func setText(_ text: String) {
        let result = lock.withLock { () -> (observer: (@Sendable (UInt64) -> Void)?, generation: UInt64) in
            textStorage = UTF16TextBuffer(text)
            cachedText = text
            generation &+= 1
            return (externalChangeObserver, generation)
        }
        result.observer?(result.generation)
    }

    public func setFormat(_ newFormat: Format) { lock.withLock { format = newFormat } }

    // MARK: Observers

    public func setSaveObserver(_ observer: (@Sendable (UInt64) -> Void)?) {
        lock.withLock { saveObserver = observer }
    }

    /// Called after a whole-buffer replacement (open or revert), not after
    /// ordinary typing.
    public func setExternalChangeObserver(_ observer: (@Sendable (UInt64) -> Void)?) {
        lock.withLock { externalChangeObserver = observer }
    }

    /// Records a write that has actually completed.
    ///
    /// `savedGeneration` only moves forward, so a late completion for an older
    /// snapshot cannot hide a newer unsaved edit.
    public func recordSuccessfulWrite(generation writtenGeneration: UInt64) {
        let observer = lock.withLock { () -> (@Sendable (UInt64) -> Void)? in
            savedGeneration = max(savedGeneration, writtenGeneration)
            return saveObserver
        }
        observer?(writtenGeneration)
    }
}
