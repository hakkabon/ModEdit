import Foundation
import JavaScriptCore
import LaTeXLanguage
import RenderedText

/// KaTeX runs in a private JavaScriptCore VM. WebKit and exported files
/// receive static MathML, including the TeX annotation for accessibility.
public enum TypesetMath {
    private final class Engine: @unchecked Sendable {
        let lock = NSLock()
        /// Results by formula. Typing in prose re-renders every formula of
        /// the document; only a changed one needs KaTeX again.
        var cache = FormulaCache(capacity: 512)
        let render: JSValue?
        init() {
            let context = JSContext()
            let packaged = Bundle.main.resourceURL?.appendingPathComponent("ModEdit_ModEditCore.bundle")
            let bundle = packaged.flatMap(Bundle.init(url:)) ?? Bundle.module
            if let url = bundle.url(forResource: "katex-0.19.1.min", withExtension: "js", subdirectory: "KaTeX"),
               let script = try? String(contentsOf: url, encoding: .utf8) {
                context?.evaluateScript(script)
            }
            render = context?.evaluateScript("""
                (function(tex, display) {
                  try { return katex.renderToString(tex, {output:'mathml', displayMode:display,
                    throwOnError:true, trust:false, maxExpand:250, maxSize:20}); }
                  catch (_) { return null; }
                })
                """)
        }
        func html(_ tex: String, display: Bool) -> String? {
            lock.lock()
            defer { lock.unlock() }
            let key = FormulaCache.Key(tex: tex, display: display)
            if let hit = cache.value(for: key) { return hit }
            guard tex.utf16.count <= 32768, let result = render?.call(withArguments: [tex, display]),
                  result.isString else {
                // Failures are cached too: the same bad input would run the
                // same expensive KaTeX failure again on every refresh.
                cache.insert(nil, for: key)
                return nil
            }
            let html = result.toString()
            cache.insert(html, for: key)
            return html
        }
    }
    private static let engine = Engine()

    public struct Formula {
        public let range: Range<Int>
        public let html: String
        public let nodes: ClosedRange<Int>
    }

    public static func formulas(_ nodes: ArraySlice<LaTeXNode>, source: NSString) -> [Formula] {
        var start: LaTeXNode?
        var openingIndex = 0
        var depth = 0
        var missing = ""
        var result: [Formula] = []
        for index in nodes.indices {
            let node = nodes[index]
            if let opening = start {
                switch node.kind {
                case .open: depth += 1
                case .close where depth > 0:
                    depth -= 1
                    if node.range.isEmpty, case .close(let name) = node.kind,
                       ["group","frac","denominator","textbf","texttt","emph","textit"].contains(name) { missing += "}" }
                case .close:
                    let body = opening.range.upperBound..<node.range.lowerBound
                    let raw = source.substring(with: NSRange(body))
                    let display: Bool
                    if case .open("math display") = opening.kind { display = true } else { display = false }
                    let html = engine.html(raw + missing, display: display)
                        ?? "<math><mtext>" + HTMLEscaping.escape(raw) + "</mtext></math>"
                    result.append(.init(range: opening.range.lowerBound..<node.range.upperBound, html: html, nodes: openingIndex...index))
                    start = nil
                default: break
                }
            } else if case .open(let name) = node.kind, name == "math" || name == "math display" {
                openingIndex = index
                start = node
                depth = 0
                missing = ""
            }
        }
        return result
    }

    /// Parse contiguous prose from its source spelling so Markdown escapes
    /// and emphasis delimiters inside TeX reach KaTeX intact.
    public static func inline(_ runs: [RenderedRun], source: NSString) -> ([RenderedRun], [Int: String]) {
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
            let formulas = formulas(current.parse(raw).nodes[...], source: raw as NSString)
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
