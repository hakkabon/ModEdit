import Foundation

/// Presentation data only: providers still own messages, ranges and repairs.
/// Bounded rope reads avoid copying the document (or a huge single line) for
/// every visible problem. No second source map or diagnostic cache is kept.
public struct DiagnosticSourceExcerpt: Sendable {
    public struct Line: Sendable {
        public let number: Int
        public let prefix: String
        public let marked: String
        public let suffix: String
        public let insertion: Bool
    }

    public let line: Int
    public let column: Int
    public let lines: [Line]

    init(buffer: UTF16TextBuffer, range: NSRange, tabWidth: Int) {
        let start = min(max(0, range.location), buffer.length)
        let end = start + min(max(0, range.length), buffer.length - start)
        let position = buffer.lineAndColumn(at: start)
        line = position.line
        column = position.column
        // A range ending at the next line's start does not mark that line.
        let last = buffer.lineAndColumn(at: max(start, end - 1)).line
        let numbers = last - line < 3 ? Array(line...last) : [line, line + 1, last]
        lines = numbers.map { number in
            let base = buffer.lineStart(atLine: number)
            let limit = number < buffer.lineCount ? buffer.lineStart(atLine: number + 1) : buffer.length
            let anchor = max(base, start)
            let lower = max(base, anchor - 80)
            let upper = min(limit, lower + min(240, limit - lower))
            // Read a small margin so visible clipping can follow composed
            // character boundaries, including surrogate pairs and emoji.
            let readStart = max(base, lower - 16)
            let readEnd = min(limit, upper + min(16, limit - upper))
            let text = buffer.string(in: NSRange(location: readStart, length: readEnd - readStart)) as NSString
            let window = text.rangeOfComposedCharacterSequences(for:
                NSRange(location: lower - readStart, length: upper - lower))
            let visible = text.substring(with: window).trimmingCharacters(in: .newlines) as NSString
            let visibleStart = readStart + window.location
            let a = min(visible.length, max(0, start - visibleStart))
            let b = min(visible.length, max(a, end - visibleStart))
            let mark = a == b ? NSRange(location: a, length: 0)
                : visible.rangeOfComposedCharacterSequences(for: NSRange(location: a, length: b - a))
            // Expand tabs before rendering. Source coordinates remain UTF-16;
            // the view measures actual glyphs rather than counting spaces.
            var cell = 0
            func expand(_ value: String) -> String {
                var output = ""
                for character in value {
                    if character == "\t" {
                        let count = max(1, tabWidth) - cell % max(1, tabWidth)
                        output += String(repeating: " ", count: count)
                        cell += count
                    } else { output.append(character); cell += 1 }
                }
                return output
            }
            let prefix = expand(visible.substring(to: mark.location))
            let marked = expand(visible.substring(with: mark))
            let suffix = expand(visible.substring(from: NSMaxRange(mark)))
            return Line(number: number, prefix: (visibleStart > base ? "…" : "") + prefix,
                marked: marked, suffix: suffix + (readStart + NSMaxRange(window) < limit ? "…" : ""),
                insertion: marked.isEmpty)
        }
    }
}
