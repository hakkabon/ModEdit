import Foundation
import IncrementalParsing

/// Converts coalesced UI snapshots into one exact native source edit. Both
/// platforms use the same UTF-16 coordinates and Character-boundary policy;
/// this includes surrogate pairs, combining sequences and CRLF boundaries.
public enum EditorSourceTransition {
    public static func change(from previous: SourceSnapshot?, to current: SourceSnapshot) throws -> SourceChange? {
        guard let previous, previous.revision != current.revision,
              let diff = SourceDiff.between(previous.text, current.text) else { return nil }
        let old = previous.text as NSString, new = current.text as NSString
        var start = diff.range.lowerBound
        var oldEnd = diff.range.upperBound
        var newEnd = start + diff.replacementLength
        func boundary(_ offset: Int, in text: String) -> Bool {
            let index = text.utf16.index(text.utf16.startIndex, offsetBy: offset)
            return String.Index(index, within: text) != nil
        }
        while start > 0 && (!boundary(start, in: previous.text) || !boundary(start, in: current.text)) { start -= 1 }
        while oldEnd < old.length && newEnd < new.length
            && (!boundary(oldEnd, in: previous.text) || !boundary(newEnd, in: current.text)) {
            oldEnd += 1; newEnd += 1
        }
        return try SourceEditBatch(baseRevision: previous.revision, resultRevision: current.revision,
            replacements: [.init(range: .init(start, oldEnd), replacement: new.substring(with: NSRange(location: start, length: newEnd - start)))])
            .applying(to: previous)
    }
}
