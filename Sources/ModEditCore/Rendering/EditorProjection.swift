import Foundation
import LaTeXLanguage
import RenderedText

enum EditorProjection: Sendable {
    case markdown(MarkdownRenderedText)
    case latex(LaTeXParser, RenderedDocument)

    var document: RenderedDocument {
        switch self { case .markdown(let text): text.document; case .latex(_, let document): document }
    }
    var lastRenderedBlockIDs: Set<BlockID> {
        switch self { case .markdown(let text): text.lastRenderedBlockIDs; case .latex: Set(document.blocks.map(\.id)) }
    }
    var lastReusedBlockIDs: Set<BlockID> {
        if case .markdown(let text) = self { text.lastReusedBlockIDs } else { [] }
    }

    mutating func apply(_ edit: SourceEdit) throws -> Set<BlockID> {
        switch self {
        case .markdown(var text):
            let invalidated = try text.apply(edit)
            self = .markdown(text)
            return invalidated
        case .latex(var parser, let old):
            guard edit.range.lowerBound >= 0, edit.range.upperBound <= old.sourceLength else {
                throw RenderedDocumentError.invalidEditRange
            }
            let source = (old.source as NSString).replacingCharacters(in: NSRange(edit.range), with: edit.replacement)
            let syntax = parser.parse(source, edit: edit.range, replacementLength: edit.replacement.utf16.count)
            self = .latex(parser, try Self.project(syntax, source: source))
            return Set(old.blocks.map(\.id))
        }
    }

    static func latex(source: String) throws -> Self {
        var parser = try LaTeXParser()
        let syntax = parser.parse(source)
        return .latex(parser, try project(syntax, source: source))
    }

    private static func project(_ syntax: LaTeXSyntax, source: String) throws -> RenderedDocument {
        var stack = [RenderedAttributes()]
        var runs: [RenderedRun] = []
        for node in syntax.nodes {
            var style = stack.last!
            switch node.kind {
            case .open(let name):
                switch name {
                case "textbf": style.isStrong = true
                case "emph", "textit": style.isEmphasis = true
                case "texttt": style.isCode = true
                case "section", "subsection", "subsubsection": style.headingLevel = name == "section" ? 2 : name == "subsection" ? 3 : 4
                default: break
                }
                stack.append(style)
            case .close: stack.removeLast()
            case .text: break
            }
            if !node.range.isEmpty {
                runs.append(.init(sourceRange: node.range, displayText: node.display,
                                  role: node.display.isEmpty ? .hiddenSyntax : .text, attributes: style))
            }
        }
        let block = RenderedBlock(id: .init(kind: .paragraph, contentHash: 0, occurrence: 0),
                                  kind: .paragraph, sourceRange: 0..<source.utf16.count, runs: runs)
        return try .init(source: source, blocks: source.isEmpty ? [] : [block])
    }
}
