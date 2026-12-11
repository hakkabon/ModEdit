import Foundation
import LaTeXLanguage
import RenderedText

public struct LaTeXSection: Identifiable, Equatable, Sendable {
    public let title: String
    public let level: Int
    public let range: Range<Int>
    // Duplicate titles are common. The opening token is unique in this revision.
    public var id: Int { range.lowerBound }
}

public enum EditorProjection: Sendable {
    case markdown(MarkdownRenderedText)
    case latex(LaTeXParser, RenderedDocument, sections: [LaTeXSection])

    public var document: RenderedDocument {
        switch self { case .markdown(let text): text.document; case .latex(_, let document, _): document }
    }
    public var lastRenderedBlockIDs: Set<BlockID> {
        switch self { case .markdown(let text): text.lastRenderedBlockIDs; case .latex: Set(document.blocks.map(\.id)) }
    }
    public var lastReusedBlockIDs: Set<BlockID> {
        if case .markdown(let text) = self { text.lastReusedBlockIDs } else { [] }
    }

    public mutating func apply(_ edit: SourceEdit) throws -> Set<BlockID> {
        switch self {
        case .markdown(var text):
            let invalidated = try text.apply(edit)
            self = .markdown(text)
            return invalidated
        case .latex(var parser, let old, _):
            guard edit.range.lowerBound >= 0, edit.range.upperBound <= old.sourceLength else {
                throw RenderedDocumentError.invalidEditRange
            }
            let source = (old.source as NSString).replacingCharacters(in: NSRange(edit.range), with: edit.replacement)
            let syntax = parser.parse(source, edit: edit.range, replacementLength: edit.replacement.utf16.count)
            self = try Self.project(syntax, parser: parser, source: source)
            return Set(old.blocks.map(\.id))
        }
    }

    public static func latex(source: String) throws -> Self {
        var parser = try LaTeXParser()
        let syntax = parser.parse(source)
        return try project(syntax, parser: parser, source: source)
    }

    private static func project(_ syntax: LaTeXSyntax, parser: LaTeXParser, source: String) throws -> Self {
        var stack = [RenderedAttributes()]
        var runs: [RenderedRun] = []
        // Zero-width recovery nodes are omitted; the CST count is a safe upper
        // bound that avoids copying the run buffer during materialization.
        runs.reserveCapacity(syntax.nodes.count)
        var sections: [LaTeXSection] = []
        var heading: (depth: Int, start: Int, level: Int, title: String)?
        var verbatimDepth: Int?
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
                // A section ends at its matching CST closer. Nested formatting
                // contributes displayed text, and a recovered closer gives an
                // unfinished title a navigable range without inventing source.
                if name == "env:verbatim" || name == "env:verbatim*" {
                    if verbatimDepth == nil { verbatimDepth = stack.count }
                }
                if ["section", "subsection", "subsubsection"].contains(name),
                   heading == nil, verbatimDepth == nil, let level = style.headingLevel {
                    heading = (stack.count, node.range.lowerBound, level - 2, "")
                }
                stack.append(style)
            case .close:
                stack.removeLast()
                if verbatimDepth == stack.count { verbatimDepth = nil }
                if let active = heading, active.depth == stack.count {
                    let title = active.title.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                    sections.append(.init(title: title, level: active.level,
                                          range: active.start..<node.range.upperBound))
                    heading = nil
                }
            case .text: break
            }
            heading?.title += node.display
            if !node.range.isEmpty {
                runs.append(.init(sourceRange: node.range, displayText: node.display,
                                  role: node.display.isEmpty ? .hiddenSyntax : .text, attributes: style))
            }
        }
        let block = RenderedBlock(id: .init(kind: .paragraph, contentHash: 0, occurrence: 0),
                                  kind: .paragraph, sourceRange: 0..<source.utf16.count, runs: runs)
        return .latex(parser, try .init(source: source, blocks: source.isEmpty ? [] : [block]), sections: sections)
    }
}
