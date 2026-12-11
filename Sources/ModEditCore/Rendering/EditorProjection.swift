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

    /// The consumer may retain presentation metadata before this boundary.
    /// Markdown's reuse check includes rendered attributes (reference edits can
    /// affect earlier blocks); LaTeX reports its sound parser restart position.
    var reusableSourcePrefixEnd: Int {
        switch self {
        case .markdown(let text):
            return text.document.blocks.first {
                !text.lastReusedBlockIDs.contains($0.id)
            }?.sourceRange.lowerBound ?? text.document.sourceLength
        case .latex(let parser, _, _): return parser.lastParsedRange.lowerBound
        }
    }

    public mutating func apply(_ edit: SourceEdit) throws -> Set<BlockID> {
        switch self {
        case .markdown(var text):
            let invalidated = try text.apply(edit)
            self = .markdown(text)
            return invalidated
        case .latex(var parser, let old, let sections):
            guard edit.range.lowerBound >= 0, edit.range.upperBound <= old.sourceLength else {
                throw RenderedDocumentError.invalidEditRange
            }
            let source = (old.source as NSString).replacingCharacters(in: NSRange(edit.range), with: edit.replacement)
            let syntax = parser.parse(source, edit: edit.range, replacementLength: edit.replacement.utf16.count)
            self = try Self.project(syntax, parser: parser, source: source,
                                    reusing: old, sections: sections)
            return Set(old.blocks.map(\.id))
        }
    }

    public static func latex(source: String) throws -> Self {
        var parser = try LaTeXParser()
        let syntax = parser.parse(source)
        return try project(syntax, parser: parser, source: source)
    }

    private static func project(_ syntax: LaTeXSyntax, parser: LaTeXParser, source: String,
                                reusing previous: RenderedDocument? = nil,
                                sections previousSections: [LaTeXSection] = []) throws -> Self {
        var stack = [RenderedAttributes()]
        var runs: [RenderedRun] = []
        // Zero-width recovery nodes are omitted; the CST count is a safe upper
        // bound that avoids copying the run buffer during materialization.
        runs.reserveCapacity(syntax.nodes.count)
        var sections: [LaTeXSection] = []
        let retainedNodes = previous == nil ? 0 : parser.reusedNodeCount
        if retainedNodes > 0, let previous {
            let restart = parser.lastParsedRange.lowerBound
            let oldRuns = previous.blocks.first?.runs ?? []
            var lower = 0, upper = oldRuns.count
            while lower < upper {
                let middle = lower + (upper - lower) / 2
                if oldRuns[middle].sourceRange.upperBound <= restart { lower = middle + 1 }
                else { upper = middle }
            }
            // A contiguous slice can use Array's bulk-copy path. A lazy
            // prefix(while:) sequence would walk every retained run again.
            runs.append(contentsOf: oldRuns.prefix(lower))
            sections.append(contentsOf: previousSections.prefix { $0.range.upperBound <= restart })
        }
        // Parser checkpoints have an empty construct stack and no unmatched
        // brace opener. The retained prefix therefore ends in the base style,
        // even after recovery; no formatting/heading state crosses the restart.
        // Copy its immutable runs once rather than recreating each run and its
        // attributes. Zero-width recovery nodes have no corresponding run.
        var heading: (depth: Int, start: Int, level: Int, title: String)?
        var verbatimDepth: Int?
        for node in syntax.nodes.dropFirst(retainedNodes) {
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
