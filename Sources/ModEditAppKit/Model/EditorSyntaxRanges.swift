import ModEditCore
import Foundation
import PL0Language
import LaTeXLanguage

/// Source ranges always refer to the current snapshot. Recovered closers can
/// guide selection, but only complete constructs are candidates for folding.
struct EditorSyntaxRanges {
    var selections: [NSRange] = []
    var folds: [NSRange] = []
    private var containers: [NSRange: NSRange] = [:]

    init(source: String, format: String) {
        let text = source as NSString
        var complete: [NSRange] = []
        if format == "pl0" {
            let result = PL0Frontend().parse(SourceSnapshot(version: 1, text: source))
            func visit(_ node: SyntaxNode) {
                selections.append(NSRange(location: node.range.location, length: node.range.length))
                if node.origin != .recovered { complete.append(NSRange(location: node.range.location, length: node.range.length)) }
                for child in node.children { visit(child) }
            }
            visit(result.root)
            selections += result.tokens.filter { !$0.range.isEmpty }.map { NSRange(location: $0.range.location, length: $0.range.length) }
        } else if format == "latex", var parser = try? LaTeXParser() {
            var stack: [(String, Int)] = []
            for node in parser.parse(source).nodes {
                if !node.range.isEmpty { selections.append(NSRange(node.range)) }
                switch node.kind {
                case .open(let name): stack.append((name, node.range.lowerBound))
                case .close:
                    if let opening = stack.popLast() {
                        let range = NSRange(location: opening.1, length: node.range.upperBound - opening.1)
                        selections.append(range)
                        if !node.range.isEmpty { complete.append(range) }
                    }
                case .text: break
                }
            }
            if case let .latex(_, _, sections) = try? EditorProjection.latex(source: source) {
                for (i, section) in sections.enumerated() {
                    let end = sections.dropFirst(i + 1).first { $0.level <= section.level }?.range.lowerBound ?? text.length
                    let range = NSRange(location: section.range.lowerBound, length: end - section.range.lowerBound)
                    selections.append(range)
                    if text.substring(with: NSRange(section.range)).hasSuffix("}") {
                        complete.append(range)
                    }
                }
            }
        }
        for range in complete where range.length > 0 {
            let firstEnd = NSMaxRange(text.lineRange(for: NSRange(location: range.location, length: 0)))
            // Leave the opening line visible as the fold's anchor.
            if firstEnd < NSMaxRange(range) {
                let fold = NSRange(location: firstEnd, length: NSMaxRange(range) - firstEnd)
                folds.append(fold)
                containers[fold] = range
            }
        }
        selections = Array(Set(selections)).filter { $0.length > 0 }.sorted { $0.length < $1.length }
        folds = Array(Set(folds)).sorted { $0.length < $1.length }
    }

    func expanded(_ selection: NSRange) -> NSRange? {
        selections.first {
            $0.location <= selection.location && NSMaxRange($0) >= NSMaxRange(selection)
                && $0 != selection
        }
    }

    func fold(at selection: NSRange) -> NSRange? {
        folds.first {
            guard let container = containers[$0] else { return false }
            return container.location <= selection.location
                && NSMaxRange(container) >= NSMaxRange(selection)
        }
    }
}
