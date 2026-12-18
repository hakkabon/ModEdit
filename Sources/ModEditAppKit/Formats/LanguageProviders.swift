import PL0Execution
import ModEditCore
import BibTeXLanguage
import CSSLanguage
import DOTLanguage
import Foundation
import GrammarLanguage
import IncrementalParsing
import LaTeXLanguage
import JSONLanguage
import LanguageTooling
import PL0Language
import MarkdownLanguageTooling

/// ModEdit adds presentation policy to the shared provider contract. External
/// language kits and permanent bundled formats occupy the same registry.
protocol EditorLanguageProvider: LanguageToolingProvider {
    var documentFormat: any DocumentFormat { get }
    var supportsSyntaxInspection: Bool { get }
    var supportsCompletion: Bool { get }
    var supportsDefinition: Bool { get }
}

extension EditorLanguageProvider {
    // `.semantics` groups several independent services. New adapters opt into
    // native commands explicitly; a default unsupported session is not a command.
    var supportsSyntaxInspection: Bool { false }
    var supportsCompletion: Bool { false }
    var supportsDefinition: Bool { false }
}

struct PL0EditorLanguageProvider: EditorLanguageProvider {
    let supportsCompletion = true
    let supportsDefinition = true
    private let provider = PL0ExecutableProvider()
    let documentFormat: any DocumentFormat = PL0Format()

    var descriptor: LanguageProviderDescriptor { provider.descriptor }
    func makeToolingSession() -> any LanguageToolingSession {
        provider.makeToolingSession()
    }
    func makeToolingSession(documentURI: String) -> any LanguageToolingSession {
        provider.makeToolingSession(documentURI: documentURI)
    }
}

struct JSONEditorLanguageProvider: EditorLanguageProvider {
    private let provider = JSONProvider()
    let documentFormat: any DocumentFormat = JSONFormat()

    var descriptor: LanguageProviderDescriptor { provider.descriptor }
    func makeToolingSession() -> any LanguageToolingSession {
        provider.makeToolingSession()
    }
}

struct GrammarEditorLanguageProvider: EditorLanguageProvider {
    private let provider = GrammarProvider()
    let documentFormat: any DocumentFormat = GrammarFormat()

    var descriptor: LanguageProviderDescriptor { provider.descriptor }
    func makeToolingSession() -> any LanguageToolingSession {
        provider.makeToolingSession()
    }
}

struct DOTEditorLanguageProvider: EditorLanguageProvider {
    private let provider = DOTProvider()
    let documentFormat: any DocumentFormat = DOTFormat()

    var descriptor: LanguageProviderDescriptor { provider.descriptor }
    func makeToolingSession() -> any LanguageToolingSession {
        provider.makeToolingSession()
    }
}

struct CSSEditorLanguageProvider: EditorLanguageProvider {
    private let provider = CSSProvider()
    let documentFormat: any DocumentFormat = CSSFormat()

    var descriptor: LanguageProviderDescriptor { provider.descriptor }
    func makeToolingSession() -> any LanguageToolingSession {
        provider.makeToolingSession()
    }
}

struct BundledFormatLanguageProvider: EditorLanguageProvider {
    let descriptor: LanguageProviderDescriptor
    let documentFormat: any DocumentFormat

    var supportsCompletion: Bool { documentFormat is MarkdownFormat }
    var supportsDefinition: Bool { documentFormat is MarkdownFormat || documentFormat is LaTeXFormat }

    init(format: any DocumentFormat,
         distribution: LanguageProviderDistribution = .bundledPermanent) {
        self.documentFormat = format
        var capabilities: Set<LanguageProviderCapability> = []
        if !format.highlightRules.isEmpty || format.scanner != nil { capabilities.insert(.syntaxHighlighting) }
        if format is LaTeXFormat { capabilities.formUnion([.diagnostics, .recovery, .semantics]) }
        if format is MarkdownFormat { capabilities.formUnion([.diagnostics, .recovery, .semantics]) }
        if format.supportsPreview { capabilities.insert(.preview) }
        descriptor = .init(
            id: format.id,
            displayName: format.displayName,
            fileExtensions: format.fileExtensions,
            distribution: distribution,
            capabilities: capabilities)
    }

    func makeToolingSession() -> any LanguageToolingSession {
        makeToolingSession(documentURI: "modedit://current-document")
    }

    func makeToolingSession(documentURI: String) -> any LanguageToolingSession {
        do { return try BundledFormatLanguageSession(format: documentFormat, documentURI: documentURI) }
        catch {
            preconditionFailure(
                "Invalid bundled \(descriptor.id) highlighting rules: \(error)")
        }
    }
}

struct EmbeddedEditorLanguageProvider: EditorLanguageProvider {
    let supportsCompletion: Bool
    let supportsDefinition: Bool
    let documentFormat: any DocumentFormat
    private let makeProvider: @Sendable () -> EmbeddedLanguageProvider

    init(host: BundledFormatLanguageProvider,
         embedded: [any LanguageToolingProvider],
         resolver: any EmbeddedLanguageRegionResolver) {
        documentFormat = host.documentFormat
        supportsCompletion = host.supportsCompletion
        supportsDefinition = host.supportsDefinition
        makeProvider = {
            EmbeddedLanguageProvider(host: host, embedded: embedded.map(CachedIslandProvider.init),
                resolver: IslandIdentityTracker(host: host.descriptor.id, resolver: resolver))
        }
    }

    var descriptor: LanguageProviderDescriptor { makeProvider().descriptor }
    func makeToolingSession() -> any LanguageToolingSession {
        makeProvider().makeToolingSession()
    }
    func makeToolingSession(documentURI: String) -> any LanguageToolingSession {
        makeProvider().makeToolingSession(documentURI: documentURI)
    }
}

actor BundledFormatLanguageSession: LanguageToolingSession {
    private let format: any DocumentFormat
    private let tokenizer: Tokenizer
    private var currentText: String?
    private var currentRevision: SourceRevision?
    private var latexParser: LaTeXParser?
    private let markdownSession: (any LanguageToolingSession)?
    private var currentSpans: [Token] = []

    private let documentURI: String
    private var labels = LaTeXLabelIndex()

    init(format: any DocumentFormat, documentURI: String = "modedit://current-document") throws {
        self.documentURI = documentURI
        self.format = format
        latexParser = format is LaTeXFormat ? try LaTeXParser() : nil
        markdownSession = format is MarkdownFormat ? MarkdownHostProvider().makeToolingSession(documentURI: documentURI) : nil
        tokenizer = try Tokenizer(
            rules: format.highlightRules, scanner: format.scanner)
    }

    func analyze(
        _ snapshot: IncrementalParsing.SourceSnapshot,
        change: IncrementalParsing.SourceChange?
    ) async throws -> LanguageProviderAnalysis {
        if let change, change.after != snapshot {
            throw LanguageProviderError.inconsistentChange
        }
        let ns = snapshot.text as NSString
        let spans = tokenizer.tokens(
            in: ns, range: NSRange(location: 0, length: ns.length))
        let edit = change?.before.revision == currentRevision && change?.replacements.count == 1
            ? change?.replacements.first : nil
        let syntax = latexParser?.parse(snapshot.text,
            edit: edit.map { $0.range.lowerBound..<$0.range.upperBound },
            replacementLength: edit?.replacementUTF16Count ?? 0)
        var diagnostics: [LanguageProviderDiagnostic] = []
        var repairs: [LanguageProviderRecoveryEdit] = []
        var serviceTokens: [LanguageProviderToken] = []
        if let syntax {
            let recovery = LaTeXRecoveryTooling(syntax)
            diagnostics += recovery.diagnostics
            repairs += recovery.recoveryEdits
        }
        if let syntax, let latexParser {
            labels.update(syntax, source: snapshot.text, parser: latexParser)
            diagnostics += labels.diagnostics
        }
        if let markdownSession {
            let analysis = try await markdownSession.analyze(snapshot, change: change)
            diagnostics += analysis.diagnostics
            repairs += analysis.recoveryEdits
            serviceTokens += analysis.tokens
        }
        currentText = snapshot.text
        currentRevision = snapshot.revision
        currentSpans = spans
        return LanguageProviderAnalysis(
            languageID: format.id,
            revision: snapshot.revision,
            tokens: spans.map {
                .init(
                    range: .init(
                        location: $0.range.location, length: $0.range.length),
                    classification: String(describing: $0.kind))
            } + serviceTokens,
            diagnostics: diagnostics, recoveryEdits: repairs,
            operations: [.init(
                operation: "highlighting",
                evidence: .init(
                    strategy: .full,
                    measurements: [.init(
                        dimension: .init(rawValue: "highlightSpans"),
                        reused: 0,
                        rebuilt: spans.count,
                        strategy: "bundled-format-tokenizer")]))])
    }

    // Native Markdown editing uses the same language-owned queries as its
    // stdio server. The bundled adapter adds highlighting, not binding policy.
    func completions(at position: ToolingPosition) async throws -> [ToolingCompletionItem] {
        guard let markdownSession else { throw LanguageToolingError.unsupportedOperation("completion") }
        return try await markdownSession.completions(at: position)
    }
    func hover(at position: ToolingPosition) async throws -> ToolingHover? {
        guard let markdownSession else { throw LanguageToolingError.unsupportedOperation("hover") }
        return try await markdownSession.hover(at: position)
    }

    func definition(at position: ToolingPosition) async throws -> ToolingLocation? {
        if let markdownSession { return try await markdownSession.definition(at: position) }
        guard latexParser != nil else { throw LanguageToolingError.unsupportedOperation("definition") }
        guard let currentText else { throw LanguageToolingError.documentNotAnalyzed }
        let map = SourceLineMap(currentText)
        guard let offset = map.offset(of: position) else { return nil }
        let target = labels.definition(at: offset)
        guard let key = target else { return nil }
        return .init(uri: documentURI, range: map.toolingRange(.init(location: key.lowerBound, length: key.count)))
    }

    func previewHTML(_ snapshot: IncrementalParsing.SourceSnapshot) async throws
        -> String? {
        guard let renderer = format.makePreviewRenderer() else {
            throw LanguageProviderError.unsupportedCapability(.preview)
        }
        return try await renderer.renderHTML(from: snapshot.text)
    }

    func semanticTokens() async throws -> ToolingSemanticTokensResult {
        guard let currentText, let currentRevision else {
            throw LanguageToolingError.documentNotAnalyzed
        }
        let tokens = semanticTokens(
            from: effectiveSpans(currentSpans), in: currentText)
        return SemanticTokenEncoder.encode(
            tokens,
            resultID: "\(format.id):\(currentRevision.rawValue)")
    }

    private func semanticTokens(
        from spans: [Token],
        in text: String
    ) -> [ToolingSemanticToken] {
        let source = text as NSString
        let lineMap = SourceLineMap(text)
        return spans.flatMap { span in
            var result: [ToolingSemanticToken] = []
            var lower = span.range.location
            let upper = NSMaxRange(span.range)
            while lower < upper {
                var lineEnd = lower
                while lineEnd < upper {
                    let unit = source.character(at: lineEnd)
                    if unit == 10 || unit == 13 { break }
                    lineEnd += 1
                }
                if lineEnd > lower {
                    result.append(.init(
                        range: lineMap.toolingRange(.init(
                            location: lower, length: lineEnd - lower)),
                        type: semanticType(span.kind)))
                }
                guard lineEnd < upper else { break }
                lower = lineEnd + 1
                if source.character(at: lineEnd) == 13,
                   lower < upper,
                   source.character(at: lower) == 10 {
                    lower += 1
                }
            }
            return result
        }
    }

    private func semanticType(_ kind: TokenKind) -> ToolingSemanticTokenType {
        switch kind {
        case .comment: .comment
        case .string, .code: .string
        case .keyword: .keyword
        case .number: .number
        case .operator, .listMarker: .operatorToken
        case .attributeName: .field
        case .argument, .optionalArgument: .parameter
        case .tag, .command, .heading: .type
        case .math, .strong, .emphasis, .link, .quote: .variable
        }
    }

    /// Highlight rules are priority ordered and may overlap. Semantic-token
    /// protocols require a disjoint stream, so split at every boundary and
    /// retain the last (highest-priority) covering span.
    private func effectiveSpans(_ spans: [Token]) -> [Token] {
        let nonEmpty = spans.enumerated().filter { $0.element.range.length > 0 }
        guard !nonEmpty.isEmpty else { return [] }

        var boundaries: [Int] = []
        boundaries.reserveCapacity(nonEmpty.count * 2)
        for (_, span) in nonEmpty {
            boundaries.append(span.range.location)
            boundaries.append(NSMaxRange(span.range))
        }
        boundaries.sort()

        let byStart = nonEmpty.sorted { $0.element.range.location < $1.element.range.location }
        let byEnd = nonEmpty.sorted { NSMaxRange($0.element.range) < NSMaxRange($1.element.range) }

        var result: [Token] = []
        var active: Set<Int> = []
        var startIndex = 0
        var endIndex = 0
        var previousBoundary: Int?

        for boundary in boundaries {
            if let prev = previousBoundary, prev == boundary { continue }
            defer { previousBoundary = boundary }

            if let lower = previousBoundary, lower < boundary,
               let winningPriority = active.max() {
                let kind = spans[winningPriority].kind
                if let previous = result.last,
                   previous.kind == kind,
                   NSMaxRange(previous.range) == lower {
                    result[result.count - 1] = Token(
                        range: NSRange(
                            location: previous.range.location,
                            length: boundary - previous.range.location),
                        kind: kind)
                } else {
                    result.append(Token(
                        range: NSRange(location: lower, length: boundary - lower),
                        kind: kind))
                }
            }

            while endIndex < byEnd.count,
                  NSMaxRange(byEnd[endIndex].element.range) <= boundary {
                active.remove(byEnd[endIndex].offset)
                endIndex += 1
            }
            while startIndex < byStart.count,
                  byStart[startIndex].element.range.location <= boundary {
                active.insert(byStart[startIndex].offset)
                startIndex += 1
            }
        }
        return result
    }
}

/// The host adds file presentation while bibliography syntax remains in its kit.
struct BibTeXEditorLanguageProvider: EditorLanguageProvider {
    private let provider = BibTeXProvider()
    let documentFormat: any DocumentFormat = BibTeXFormat()
    var descriptor: LanguageProviderDescriptor { provider.descriptor }
    func makeToolingSession() -> any LanguageToolingSession { provider.makeToolingSession() }
}
