import Foundation
import LaTeXLanguage
import LaTeXRendering
import RenderedText

/// Bridges Markdown's run boundaries to the kit's rendered LaTeX formulas.
/// It owns only Markdown exclusions and source-coordinate translation; TeX
/// recovery, MathML generation, caching and resources belong to LaTeXRendering.
enum MarkdownMath {
    /// Parse contiguous prose from its source spelling so Markdown escapes
    /// and emphasis delimiters inside TeX reach KaTeX intact.
    static func inline(_ runs: [RenderedRun], source: NSString) -> ([RenderedRun], [Int: String]) {
        var output: [RenderedRun] = [], markup: [Int: String] = [:]
        var group: [RenderedRun] = []
        // Created on the first paragraph that contains math and reused for
        // the rest: each `parse(_:)` without an edit starts from scratch.
        var parser: LaTeXParser?
        func flush() {
            guard let first = group.first, let last = group.last else { return }
            defer { group.removeAll(keepingCapacity: true) }
            let base = first.sourceRange.lowerBound
            let raw = source.substring(with: NSRange(base..<last.sourceRange.upperBound))
            guard raw.contains("$") || raw.contains("\\(") || raw.contains("\\["),
                  var current = parser ?? (try? LaTeXParser()) else { output += group; return }
            let formulas = LaTeXMath.formulas(current.parse(raw).nodes[...], source: raw as NSString)
            parser = current
            var index = 0
            for run in group {
                var cursor = run.sourceRange.lowerBound
                func emit(to end: Int) {
                    guard cursor < end else { return }
                    let range = cursor..<end
                    if range == run.sourceRange { output.append(run) }
                    else {
                        let text = run.displayText.isEmpty ? "" : source.substring(with: NSRange(range))
                        output.append(.init(sourceRange: range, displayText: text, role: run.role, attributes: run.attributes))
                    }
                }
                while index < formulas.count {
                    let f = formulas[index]
                    let lower = base + f.range.lowerBound, upper = base + f.range.upperBound
                    if lower >= run.sourceRange.upperBound { break }
                    if cursor <= lower {
                        emit(to: lower)
                        markup[lower] = f.html
                        output.append(.init(sourceRange: lower..<upper, displayText: "math", attributes: run.attributes))
                    }
                    cursor = min(run.sourceRange.upperBound, upper)
                    if upper > run.sourceRange.upperBound { break }
                    index += 1
                }
                emit(to: run.sourceRange.upperBound)
            }
        }
        for run in runs {
            if run.attributes.isCode || run.attributes.isImage || run.attributes.isHTML || run.role == .html {
                flush(); output.append(run)
            } else {
                if let previous = group.last, previous.sourceRange.upperBound != run.sourceRange.lowerBound
                    || previous.attributes.linkDestination != run.attributes.linkDestination { flush() }
                group.append(run)
            }
        }
        flush()
        return (output, markup)
    }
}
