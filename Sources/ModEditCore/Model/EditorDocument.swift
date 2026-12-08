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
final class EditorDocument: @unchecked Sendable {

    /// A consistent copy of the current document state.
    struct Content: Sendable {
        var text: String
        var encoding: String.Encoding
        var byteOrderMark: TextIO.ByteOrderMark?
        var format: any DocumentFormat

        var hasUTF8BOM: Bool { byteOrderMark == .utf8 }
    }

    /// An immutable copy of exactly what must be written to disk.
    ///
    /// `generation` identifies the edit state the text was taken from. A save
    /// completion records this value, so a write that was overtaken by newer
    /// edits cannot mark those edits clean.
    struct Snapshot: Sendable {
        let text: String
        let encoding: String.Encoding
        let byteOrderMark: TextIO.ByteOrderMark?
        let generation: UInt64

        var hasUTF8BOM: Bool { byteOrderMark == .utf8 }
    }

    private let lock = NSLock()
    /// The formats this document may use. Injected so tests (and future
    /// user-defined formats) do not have to mutate a global singleton.
    let registry: FormatRegistry
    private var textStorage: UTF16TextBuffer
    /// Immutable materialization shared by all readers of the current revision.
    /// Invalidated under the same lock as edits; retained save snapshots stay valid.
    private var cachedText: String? = ""
    private var encoding: String.Encoding
    private var byteOrderMark: TextIO.ByteOrderMark?
    private var format: any DocumentFormat
    private var generation: UInt64 = 0
    private var savedGeneration: UInt64 = 0
    private var saveObserver: (@Sendable (UInt64) -> Void)?
    private var externalChangeObserver: (@Sendable (UInt64) -> Void)?

    /// A thread-safe copy of the current content.
    var content: Content {
        lock.withLock {
            Content(text: materializedText(), encoding: encoding,
                    byteOrderMark: byteOrderMark, format: format)
        }
    }

    var text: String { lock.withLock { materializedText() } }
    /// UTF-16 length without materialising the text.
    var textLength: Int { lock.withLock { textStorage.length } }

    /// A text snapshot only if the document is within `limit` UTF-16 units.
    ///
    /// The length check and the copy happen under the same lock, so a preview
    /// can never observe a short document and then copy a grown one. Returning
    /// `nil` lets the caller skip a whole-document copy for very large files.
    func textSnapshot(upTo limit: Int) -> String? {
        lock.withLock {
            guard textStorage.length <= limit else { return nil }
            return materializedText()
        }
    }
    /// Copies a bounded UTF-16 window without flattening the rest of the rope.
    /// Like replaceText, the caller must supply a range within this revision.
    func text(in range: NSRange) -> String {
        lock.withLock { textStorage.string(in: range) }
    }

    /// Only call while holding lock. Whole-document consumers still pay O(n)
    /// once after an edit, but preview, saving and analysis share that result.
    private func materializedText() -> String {
        if let cachedText { return cachedText }
        let text = textStorage.string()
        cachedText = text
        return text
    }

    var textGeneration: UInt64 { lock.withLock { generation } }
    var isDirty: Bool { lock.withLock { generation != savedGeneration } }
    var currentFormat: any DocumentFormat { lock.withLock { format } }

    /// Number of logical lines, at least one.
    var numberOfLines: Int { lock.withLock { textStorage.lineCount } }

    /// One-based line and column for a UTF-16 offset, clamped to the document.
    func lineAndColumn(at location: Int) -> (line: Int, column: Int) {
        lock.withLock {
            textStorage.lineAndColumn(at: location)
        }
    }

    /// UTF-16 offset at the start of a one-based line, clamped to the last line.
    func lineStart(atLine line: Int) -> Int {
        lock.withLock {
            textStorage.lineStart(atLine: line)
        }
    }

    /// Whether `location` is the start of a logical line.
    func isLineStart(at location: Int) -> Bool {
        lock.withLock {
            guard location >= 0, location <= textStorage.length else { return false }
            return textStorage.isLineStart(at: location)
        }
    }

    /// A new, empty document using `registry`'s fallback format.
    init(registry: FormatRegistry = .standard) {
        self.registry = registry
        textStorage = UTF16TextBuffer()
        encoding = .utf8
        byteOrderMark = nil
        format = registry.fallback
    }

    /// Atomically captures the text, encoding, BOM and edit generation.
    ///
    /// This is the only method that should be used to produce bytes for saving.
    /// Reading `content` and `textGeneration` separately would allow an edit
    /// between the two reads to make the snapshot internally inconsistent.
    func snapshot() -> Snapshot {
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
    func load(_ decoded: TextIO.Decoded, format newFormat: any DocumentFormat) {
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
    func replaceText(in range: NSRange, with replacement: String) -> UInt64 {
        lock.withLock {
            textStorage.replace(in: range, with: replacement)
            cachedText = nil
            generation &+= 1
            return generation
        }
    }

    /// Replaces the whole text programmatically (tests and external reloads).
    func setText(_ text: String) {
        let result = lock.withLock { () -> (observer: (@Sendable (UInt64) -> Void)?, generation: UInt64) in
            textStorage = UTF16TextBuffer(text)
            cachedText = text
            generation &+= 1
            return (externalChangeObserver, generation)
        }
        result.observer?(result.generation)
    }

    func setFormat(_ newFormat: any DocumentFormat) { lock.withLock { format = newFormat } }

    // MARK: Observers

    func setSaveObserver(_ observer: (@Sendable (UInt64) -> Void)?) {
        lock.withLock { saveObserver = observer }
    }

    /// Called after a whole-buffer replacement (open or revert), not after
    /// ordinary typing.
    func setExternalChangeObserver(_ observer: (@Sendable (UInt64) -> Void)?) {
        lock.withLock { externalChangeObserver = observer }
    }

    /// Records a write that has actually completed.
    ///
    /// `savedGeneration` only moves forward, so a late completion for an older
    /// snapshot cannot hide a newer unsaved edit.
    func recordSuccessfulWrite(generation writtenGeneration: UInt64) {
        let observer = lock.withLock { () -> (@Sendable (UInt64) -> Void)? in
            savedGeneration = max(savedGeneration, writtenGeneration)
            return saveObserver
        }
        observer?(writtenGeneration)
    }
}
