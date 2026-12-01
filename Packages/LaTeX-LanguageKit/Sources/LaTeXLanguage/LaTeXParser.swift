import Foundation
import Grammar
import IncrementalParsing
import Lexer
import Parser

/// Lossless linear CST. Opening and closing nodes delimit children in source order.
/// A synthetic closing node has zero width and a corresponding insertion repair.
public struct LaTeXNode: Sendable {
    public enum Kind: Sendable { case open(String), close(String), text }
    public let kind: Kind
    public let range: Range<Int>
    public let display: String
}

public struct LaTeXDelimiter: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

public struct LaTeXSyntax: Sendable {
    public var nodes: [LaTeXNode] = []
    fileprivate var missing: [(LaTeXDelimiter, Int)] = []
    public var repairs: [RecoveryAction<String, Int>] {
        missing.map { .insert($0.0.rawValue, at: $0.1) }
    }
    public var recovery: LanguageRecoveryModel<LaTeXDelimiter, GrammarLexicalToken> {
        .init(events: missing.enumerated().map { sequence, missing in
            let (delimiter, offset) = missing
            return .init(id: "latex-\(offset)-\(sequence)", sequence: sequence,
                         action: .insert(kind: delimiter, at: offset), expected: [delimiter],
                         diagnosticIDs: [], cost: 1)
        }, expectations: missing.map { .init(offset: $0.1, kinds: [$0.0]) })
    }
}

public struct LaTeXParser: Sendable {
    private static let rules: [(String, String)] = [
        ("environment", #"\\(?:begin|end)\{[A-Za-z*]+\}"#),
        ("format", #"\\(?:textbf|emph|textit|texttt|section\*?|subsection\*?|subsubsection\*?|frac)\{"#),
        ("command", #"\\(?:[A-Za-z]+|[^\r\n])"#), ("comment", #"%[^\r\n]*"#),
        ("math", #"\$\$?"#), ("open", #"\{"#), ("close", #"\}"#),
        ("script", #"[\^_](?:\{|[^\s{}$\\])"#),
        ("break", #"\r\n|[\r\n]"#), ("dash", "-{2,3}"), ("space", "~"),
        ("text", #"[^\\%$\{\}\^_\r\n~\-]+"#), ("literal", "(?s:.)")
    ]
    private var lexer: RestartAndConvergeTokenizer<GrammarDrivenLexer>
    private struct Checkpoint: Sendable {
        let tokens: Int
        let nodes: Int
    }
    private var checkpoints: [Checkpoint] = []
    public private(set) var lastParsedRange = 0..<0
    public private(set) var reusedNodeCount = 0
    private var previous = LaTeXSyntax()
    private var revision: UInt64 = 0

    public init() throws {
        let specification = LexicalSpecification(rules: Self.rules.enumerated().map { index, rule in
            .init(name: rule.0, matcher: .regularExpression(rule.1), priority: index)
        })
        lexer = .init(scanner: try GrammarDrivenLexer(specification: specification))
    }

    public mutating func parse(_ source: String, edit: Range<Int>? = nil,
                               replacementLength: Int = 0) -> LaTeXSyntax {
        let change = edit.map { IncrementalLexerEdit(baseRevision: revision, replacedRange: $0,
                                                     replacementLength: replacementLength) }
        revision += 1
        let scan = lexer.tokenize(revision: revision, text: source, edit: change)
        let tokens = scan.output.tokens
        checkpoints = Array(checkpoints.prefix { $0.tokens <= scan.metrics.reusedPrefixTokenCount })
        let restart = checkpoints.last?.tokens ?? 0
        var tree = LaTeXSyntax()
        let checkpointsBeforeParse = checkpoints.last?.nodes ?? 0
        tree.nodes = Array(previous.nodes.prefix(checkpointsBeforeParse))
        // A balanced group can cross a line. An unmatched opening brace
        // synchronizes at the newline so the following prose stays editable.
        var openings: [Int] = []
        var paired = Set<Int>()
        for i in restart..<tokens.count {
            let token = tokens[i]
            if token.kind == "open" || token.kind == "format" || (token.kind == "script" && token.lexeme.last == "{") {
                openings.append(i)
            } else if token.kind == "close", let open = openings.popLast() {
                paired.insert(open)
            }
        }
        var stack: [(name: String, end: String, multiline: Bool)] = []
        var mathDepth = 0
        var denominator = false
        func close(_ range: Range<Int>, repair: Bool) {
            let frame = stack.removeLast()
            if frame.name.hasPrefix("math") { mathDepth -= 1 }
            tree.nodes.append(.init(kind: .close(frame.name), range: range, display: ""))
            if repair { tree.missing.append((.init(rawValue: frame.end), range.lowerBound)) }
        }
        for index in restart..<tokens.count {
            let token = tokens[index]
            let value = token.lexeme, range = token.range
            let start = range.lowerBound
            var name: String?
            var end = "}"
            var display = value
            let startsDenominator = denominator && value == "{"
            denominator = false
            switch token.kind {
            case "$EOF", "break":
                // Recover inline constructs at line boundaries. Display math and
                // named environments can span lines.
                while let frame = stack.last,
                      token.kind == "$EOF" || !frame.multiline {
                    close(start..<start, repair: true)
                }
                if token.kind == "$EOF" { continue }
            case "format": name = String(value.dropFirst().dropLast()).trimmingCharacters(in: CharacterSet(charactersIn: "*"))
            case "open": name = startsDenominator ? "denominator" : "group"
            case "environment":
                let env = String(value.split(separator: "{")[1].dropLast())
                if value.hasPrefix("\\begin") { name = "env:" + env; end = "\\end{" + env + "}" }
            case "math", "command":
                if let symbol = Self.symbols[String(value.dropFirst())] { display = symbol }
                else if ["$", "$$", "\\(" , "\\["].contains(value), stack.last?.end != value {
                    name = ["$$", "\\["].contains(value) ? "math display" : "math"
                    end = value == "\\(" ? "\\)" : value == "\\[" ? "\\]" : value
                } else if value == "\\\\" { display = "\n" }
                else if value.count == 2 && value.first == "\\" { display = String(value.dropFirst()) }
            case "script" where mathDepth > 0:
                name = value.first == "^" ? "sup" : "sub"
                if value.last != "{" {
                    tree.nodes.append(.init(kind: .open(name!), range: start..<start+1, display: ""))
                    tree.nodes.append(.init(kind: .text, range: start+1..<range.upperBound, display: String(value.dropFirst())))
                    tree.nodes.append(.init(kind: .close(name!), range: range.upperBound..<range.upperBound, display: ""))
                    continue
                }
            case "comment": display = ""
            case "dash": display = value.count == 3 ? "—" : "–"
            case "space": display = " "
            default: break
            }
            if (token.kind == "environment" && value.hasPrefix("\\end{")) || value == "}" {
                if stack.last?.end != value, let match = stack.lastIndex(where: { $0.end == value }) {
                    while stack.count > match + 1 { close(start..<start, repair: true) }
                }
            }
            if let name {
                stack.append((name, end, paired.contains(index) || name.hasPrefix("env:") || name == "math display"))
                if name.hasPrefix("math") { mathDepth += 1 }
                tree.nodes.append(.init(kind: .open(name), range: range, display: startsDenominator ? "/" : ""))
            } else if stack.last?.end == value {
                denominator = stack.last?.name == "frac"
                close(range, repair: false)
            } else {
                tree.nodes.append(.init(kind: .text, range: range, display: display))
            }
            if token.kind == "break", stack.isEmpty, tree.missing.isEmpty {
                checkpoints.append(.init(tokens: index + 1, nodes: tree.nodes.count))
            }
        }
        lastParsedRange = (restart < tokens.count ? tokens[restart].range.lowerBound : source.utf16.count)..<source.utf16.count
        reusedNodeCount = checkpointsBeforeParse
        previous = tree
        return tree
    }
}
