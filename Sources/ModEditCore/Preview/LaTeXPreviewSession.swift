import Foundation
import LaTeXLanguage

/// The smallest single replacement that turns one string into another, in
/// UTF-16 units (the unit the incremental parsers use).
public struct SourceDiff: Equatable {
    public let range: Range<Int>
    public let replacementLength: Int

    /// `nil` when the strings are equal.
    ///
    /// The preview receives whole snapshots, not edits, so the edit is
    /// recovered by trimming the common prefix and suffix. That is a linear
    /// scan with no allocation, far cheaper than lexing, and for a typing edit
    /// it yields exactly the typed change. Boundaries never split a surrogate
    /// pair.
    public static func between(_ old: String, _ new: String) -> SourceDiff? {
        let a = old.utf16, b = new.utf16
        var prefix = 0
        var ai = a.startIndex, bi = b.startIndex
        while ai != a.endIndex, bi != b.endIndex, a[ai] == b[bi] {
            ai = a.index(after: ai)
            bi = b.index(after: bi)
            prefix += 1
        }
        if ai == a.endIndex, bi == b.endIndex { return nil }
        // Do not stop between the halves of a surrogate pair.
        if prefix > 0, UTF16.isLeadSurrogate(a[a.index(before: ai)]) {
            ai = a.index(before: ai)
            bi = b.index(before: bi)
            prefix -= 1
        }

        var oldEnd = a.endIndex, newEnd = b.endIndex
        var suffix = 0
        let oldLength = a.count, newLength = b.count
        while oldEnd > ai, newEnd > bi {
            let x = a.index(before: oldEnd), y = b.index(before: newEnd)
            guard a[x] == b[y] else { break }
            oldEnd = x
            newEnd = y
            suffix += 1
        }
        if suffix > 0, oldEnd != a.endIndex, UTF16.isTrailSurrogate(a[oldEnd]) {
            oldEnd = a.index(after: oldEnd)
            newEnd = b.index(after: newEnd)
            suffix -= 1
        }
        return SourceDiff(range: prefix..<(oldLength - suffix),
                          replacementLength: newLength - suffix - prefix)
    }
}

/// Keeps one incremental LaTeX parser for the document being previewed.
///
/// Every preview refresh used to build a fresh parser and lex the whole
/// document. The session instead feeds the parser the difference from the
/// previous snapshot, so the lexer and parser reuse everything before the edit
/// (and the converged suffix). Rendering the resulting nodes to HTML is still
/// a whole-document step.
public actor LaTeXPreviewSession {
    public init() {}

    private var parser: LaTeXParser?
    private var previous: String?

    /// The parse of `source`, incremental when a previous snapshot exists.
    public func syntax(for source: String) throws -> LaTeXSyntax {
        var current = try parser ?? LaTeXParser()
        let syntax: LaTeXSyntax
        if let old = previous, let diff = SourceDiff.between(old, source) {
            syntax = current.parse(source, edit: diff.range, replacementLength: diff.replacementLength)
        } else if previous == source, let last = lastSyntax {
            syntax = last
        } else {
            syntax = current.parse(source)
        }
        parser = current
        previous = source
        lastSyntax = syntax
        return syntax
    }

    private var lastSyntax: LaTeXSyntax?
}
