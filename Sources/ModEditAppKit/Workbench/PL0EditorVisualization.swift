import ModEditCore
import Foundation
import PL0Language
import IncrementalParsing

/// Editor-facing projection of a parse result. Keeping this smaller than
/// `ParseResult` avoids publishing the full CST and token stream through the
/// editor model merely to draw diagnostics.
struct PL0EditorVisualization: Sendable, Equatable {
    enum AnnotationKind: String, Sendable {
        case error
        case warning
        case information
        case missingToken
        case skippedToken
    }

    struct Annotation: Sendable, Equatable, Identifiable {
        let id: String
        let kind: AnnotationKind
        let range: SourceRange
        let message: String
    }

    let version: UInt64
    let annotations: [Annotation]
    let problemCount: Int
    let recoveryCount: Int
    struct Insertion: Equatable, Sendable {
        let offset: Int
        let spelling: String
        init?(_ terminal: String, at offset: Int, isValidatedLiteral: Bool = false) {
            let literal = terminal.count >= 2 && terminal.first == "'" && terminal.last == "'"
                ? String(terminal.dropFirst().dropLast()) : terminal
            let punctuation = ["semicolon": ";", "period": ".", "rightParen": ")", "leftParen": "(",
                               "assign": ":=", "equal": "=", "comma": ",", "plus": "+", "minus": "-",
                               "star": "*", "slash": "/", "less": "<", "greater": ">",
                               "lessEqual": "<=", "greaterEqual": ">=", "notEqual": "#"]
            let keywords = ["begin", "end", "then", "do", "if", "while", "call", "procedure", "var", "const", "odd"]
            let spelling = punctuation[literal] ?? literal
            // Multi-cell Markdown repairs contain spaces between literal
            // separators. Permit those without exposing category names, blank
            // hints, tabs or multiline text as inline glyphs.
            let punctuationOnly = spelling.contains { $0.isPunctuation || $0.isSymbol }
                && spelling.allSatisfy { $0.isPunctuation || $0.isSymbol || $0 == " " }
            let namedLiteral = !spelling.contains(where: \.isWhitespace)
                && (keywords.contains(spelling) || (spelling.hasPrefix("\\end{") && spelling.hasSuffix("}")))
            let validated = isValidatedLiteral && spelling.count <= 128
                && !spelling.trimmingCharacters(in: .whitespaces).isEmpty
                && spelling.allSatisfy { !$0.isWhitespace || $0 == " " }
                && !spelling.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
            guard offset >= 0, !spelling.isEmpty, punctuationOnly || namedLiteral || validated else { return nil }
            self.offset = offset
            self.spelling = spelling
        }
    }
    let insertions: [Insertion]

    init(analysis: LanguageProviderAnalysis,
         insertionReplacements: [LanguageProviderRecoveryEdit: String]? = nil) {
        version = analysis.revision.rawValue
        problemCount = analysis.diagnostics.count
        recoveryCount = analysis.recoveryEdits.count
        if let insertionReplacements {
            // The Problems pane folds nested JSON closers into one edit and
            // suppresses an unusable comma at EOF. Draw that exact edit once.
            var seen = Set<LanguageProviderRecoveryEdit>()
            insertions = analysis.recoveryEdits.compactMap { edit in
                guard let spelling = insertionReplacements[edit], seen.insert(edit).inserted else { return nil }
                let offset: Int
                switch edit.action {
                case .insert(_, let position): offset = position
                // Kits can supply a concrete insertion, including whitespace,
                // through the existing zero-width replacement contract. The
                // ghost must mirror Problems rather than guess a token name.
                case .replace(_, let range, _) where range.length == 0: offset = range.location
                default: return nil
                }
                // Validated literal repairs may insert line delimiters. Keep
                // the real edit in Problems, but draw return symbols in the
                // single-line ghost; never introduce layout/storage newlines.
                let glyphs = spelling.replacingOccurrences(of: "\r\n", with: "↵")
                    .replacingOccurrences(of: "\r", with: "↵").replacingOccurrences(of: "\n", with: "↵")
                return Insertion(glyphs, at: offset, isValidatedLiteral: true)
            }
        } else {
            insertions = analysis.recoveryEdits.compactMap {
                guard case let .insert(terminal, offset) = $0.action else { return nil }
                return Insertion(terminal, at: offset)
            }
        }
        annotations = analysis.diagnostics.enumerated().map { index, diagnostic in
            let kind: AnnotationKind = switch diagnostic.severity {
            case .error: .error
            case .warning: .warning
            case .information: .information
            }
            return Annotation(id: "diagnostic:\(index):\(diagnostic.id)",
                              kind: kind, range: diagnostic.range, message: diagnostic.message)
        }
    }

    init(result: ParseResult) {
        version = result.version
        problemCount = result.diagnostics.count
        recoveryCount = result.recovery.events.count
        insertions = result.recovery.events.compactMap {
            guard case let .insert(kind, offset) = $0.action else { return nil }
            return Insertion(kind.rawValue, at: offset)
        }

        var projected = result.diagnostics.enumerated().map { index, diagnostic in
            let kind: AnnotationKind = switch diagnostic.severity {
            case .error: .error
            case .warning: .warning
            case .information: .information
            }
            return Annotation(id: "diagnostic:\(index):\(diagnostic.id)",
                              kind: kind, range: diagnostic.range,
                              message: diagnostic.message)
        }
        projected.append(contentsOf: result.recovery.events.map { event in
            let kind: AnnotationKind
            switch event.action {
            case .insert: kind = .missingToken
            case .delete: kind = .skippedToken
            }
            return Annotation(id: "recovery:\(event.id)", kind: kind,
                              range: event.action.range,
                              message: event.action.summary)
        })
        annotations = projected
    }
}

struct EditorRevealRequest: Equatable {
    let id: UInt64
    let range: SourceRange
}

struct EditorSourceReplacementRequest: Equatable {
    let id: UInt64
    let text: String
    let range: SourceRange?
    let revision: UInt64
}
