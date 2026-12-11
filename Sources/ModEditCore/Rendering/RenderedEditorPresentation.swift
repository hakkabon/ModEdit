import Foundation
import RenderedText

/// One run of the rendered projection, as seen by the editor host.
///
/// Unlike `RenderedRun`, this records how the run should be presented in the
/// editor: visible text, collapsed syntax, or the raw source of the line that
/// currently contains the caret.
public struct RenderedEditorSpan: Hashable, Sendable {
    /// UTF-16 source range. Spans tile the source exactly like their runs.
    public let sourceRange: Range<Int>
    /// Collapsed syntax outside the active line. These characters remain in
    /// storage so offsets, undo and saving are unchanged.
    public let isHidden: Bool
    /// Part of the line under the caret. The editor shows the literal source
    /// here so markup can be edited without switching modes.
    public let isRaw: Bool
    /// The text the projection wants displayed. It may differ from the source
    /// spelling for entities, escapes, list markers, thematic breaks and
    /// inline code.
    public let displayText: String
    /// Whether the host should substitute `displayText` for the source
    /// spelling. Raw and hidden spans never substitute.
    public let isSubstitution: Bool
    public let role: RenderedRunRole
    public let attributes: RenderedAttributes

    public var displayLength: Int {
        if isHidden { return 0 }
        return isSubstitution ? displayText.utf16.count : sourceRange.count
    }
}

/// One source range whose visible spelling differs from its rendered display
/// text. The host replaces glyphs without touching `NSTextStorage`.
public struct RenderedEditorSubstitution: Hashable, Sendable {
    public let sourceRange: Range<Int>
    public let displayText: String
    public let role: RenderedRunRole

    public var displayLength: Int { displayText.utf16.count }
}

/// A Markdown image whose destination the editor may draw as a real attachment.
///
/// `sourceRange` covers the complete `![alt](destination)` syntax, not just the
/// alt-text run the projection exposes. `isStandalone` is true when the image
/// is the only content on its line, which is the case the editor can lay out at
/// its natural aspect ratio without disturbing surrounding text.
public struct RenderedEditorImage: Hashable, Sendable {
    public let sourceRange: Range<Int>
    public let destination: String
    public let altText: String
    public let isStandalone: Bool
}

/// The Markdown projection used by live rendered editing.
///
/// The editor keeps the Markdown source in `NSTextStorage`. This value owns the
/// platform-neutral projection and answers two questions the host cannot:
/// which source ranges are syntax that can be collapsed, and how a caret moves
/// through the document when collapsed syntax has no display width.
///
/// Display width is *not* the same as raw source width. `nextSourceOffset`
/// therefore walks display offsets outside the caret's line, while movement
/// inside the caret's line is plain source movement because that line shows
/// its markup.
public struct RenderedEditorPresentation: Sendable {
    public private(set) var text: EditorProjection
    /// Display-only substitutions outside the raw caret line. Sorted by source
    /// range, matching the runs of `text.document`.
    public private(set) var substitutions: [RenderedEditorSubstitution]
    /// Images the editor may draw, sorted by source range.
    public private(set) var images: [RenderedEditorImage]

    public init(source: String, renderer: MarkdownRenderer = MarkdownRenderer(), latex: Bool = false) throws {
        self.text = try latex ? .latex(source: source) : .markdown(MarkdownRenderedText(source: source, renderer: renderer))
        (self.substitutions, self.images) = Self.makeMetadata(in: text.document)
    }

    public var source: String { text.document.source }
    public var sourceLength: Int { text.document.sourceLength }
    public var displayLength: Int { text.document.displayLength }

    /// Applies one UTF-16 source edit and incrementally reuses unchanged
    /// blocks.
    @discardableResult
    public mutating func apply(_ edit: SourceEdit) throws -> Set<BlockID> {
        let oldSource = source as NSString
        let invalidated = try text.apply(edit)
        let retainedEnd = min(edit.range.lowerBound, text.reusableSourcePrefixEnd)
        // Image standalone status depends on the whole source line, not just
        // its run. Retain only complete, unchanged lines. Also back up before
        // a run crossing this boundary when comparing its UTF-16 spelling.
        let prefixEnd = oldSource.lineRange(for: NSRange(location: retainedEnd, length: 0)).location
        (substitutions, images) = Self.makeMetadata(in: text.document,
            retaining: substitutions, images: images, before: prefixEnd)
        return invalidated
    }

    /// One construction path for initial/full metadata and incremental updates.
    /// Kept internal so the component campaign can compare both policies against
    /// exactly the same document, without reparsing or changing production mode.
    static func makeMetadata(in document: RenderedDocument,
                             retaining substitutions: [RenderedEditorSubstitution] = [],
                             images: [RenderedEditorImage] = [], before prefixEnd: Int = 0)
        -> (substitutions: [RenderedEditorSubstitution], images: [RenderedEditorImage]) {
        (replacingSuffix(of: substitutions,
            with: makeSubstitutions(in: document, startingAt: prefixEnd),
            after: prefixEnd, range: { $0.sourceRange }),
         replacingSuffix(of: images,
            with: makeImages(in: document, startingAt: prefixEnd),
            after: prefixEnd, range: { $0.sourceRange }))
    }

    /// A single final buffer preserves value semantics for earlier snapshots.
    /// An unchanged metadata array can be shared outright (commonly images).
    private static func replacingSuffix<Element>(of previous: [Element], with suffix: [Element],
                                                 after offset: Int,
                                                 range: (Element) -> Range<Int>) -> [Element] {
        let count = firstEndingAfter(offset, in: previous, range: range)
        if count == 0 { return suffix }
        if count == previous.count && suffix.isEmpty { return previous }
        var result: [Element] = []
        result.reserveCapacity(count + suffix.count)
        result.append(contentsOf: previous.prefix(count))
        result.append(contentsOf: suffix)
        return result
    }

    /// The substitution covering `offset`, if any.
    public func substitution(at offset: Int) -> RenderedEditorSubstitution? {
        var low = 0
        var high = substitutions.count - 1
        while low <= high {
            let middle = (low + high) / 2
            let candidate = substitutions[middle]
            if offset < candidate.sourceRange.lowerBound {
                high = middle - 1
            } else if offset >= candidate.sourceRange.upperBound {
                low = middle + 1
            } else {
                return candidate
            }
        }
        return nil
    }

    /// All spans that intersect `range`, in source order.
    ///
    /// A span intersecting `activeLine` is marked `isRaw`, including runs that
    /// cross the line boundary. Runs are line-scoped for the Markdown renderer,
    /// so this keeps the whole caret line literal without splitting display
    /// substitutions.
    public func spans(intersecting range: Range<Int>,
               activeLine: Range<Int>?) -> [RenderedEditorSpan] {
        guard range.lowerBound < range.upperBound else { return [] }
        let lower = max(0, range.lowerBound)
        let upper = min(sourceLength, range.upperBound)
        guard lower < upper else { return [] }
        let query = lower..<upper

        var spans: [RenderedEditorSpan] = []
        var subIndex = firstSubstitutionIndex(atOrAfter: query.lowerBound)
        // RenderedDocument validates ordered, nonempty blocks and runs. Search
        // those existing arrays rather than building another index on each edit.
        // This matters especially for LaTeX, which projects one large block.
        let blocks = text.document.blocks
        let firstBlock = Self.firstEndingAfter(query.lowerBound, in: blocks) { $0.sourceRange }
        for block in blocks[firstBlock...] {
            if block.sourceRange.lowerBound >= query.upperBound { break }
            let firstRun = Self.firstEndingAfter(query.lowerBound, in: block.runs) { $0.sourceRange }
            for run in block.runs[firstRun...] {
                if run.sourceRange.lowerBound >= query.upperBound { break }
                while subIndex < substitutions.count,
                      substitutions[subIndex].sourceRange.upperBound <= run.sourceRange.lowerBound {
                    subIndex += 1
                }
                let isRaw = activeLine.map { $0.overlaps(run.sourceRange) } ?? false
                let isHidden = run.displayLength == 0 && !isRaw
                let isSubstitution = !isRaw && !isHidden
                    && subIndex < substitutions.count
                    && substitutions[subIndex].sourceRange.lowerBound <= run.sourceRange.lowerBound
                    && run.sourceRange.lowerBound < substitutions[subIndex].sourceRange.upperBound
                spans.append(RenderedEditorSpan(
                    sourceRange: run.sourceRange,
                    isHidden: isHidden,
                    isRaw: isRaw,
                    displayText: run.displayText,
                    isSubstitution: isSubstitution,
                    role: run.role,
                    attributes: run.attributes))
            }
        }
        return spans
    }

    /// First range whose end exceeds the query start. Exact boundary matches
    /// belong to the following range, preserving half-open UTF-16 semantics.
    private static func firstEndingAfter<Element>(
        _ offset: Int, in elements: [Element], range: (Element) -> Range<Int>
    ) -> Int {
        var lower = 0
        var upper = elements.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if range(elements[middle]).upperBound <= offset { lower = middle + 1 }
            else { upper = middle }
        }
        return lower
    }

    private func firstSubstitutionIndex(atOrAfter offset: Int) -> Int {
        var low = 0
        var high = substitutions.count
        while low < high {
            let middle = (low + high) / 2
            if substitutions[middle].sourceRange.upperBound <= offset {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }

    /// Every span in the document.
    public func spans(activeLine: Range<Int>?) -> [RenderedEditorSpan] {
        spans(intersecting: 0..<max(1, sourceLength), activeLine: activeLine)
    }

    /// The source line containing `offset`, including its newline.
    ///
    /// At an offset after a trailing newline this returns the empty final line.
    public func lineRange(containing offset: Int) -> Range<Int> {
        let text = source as NSString
        let location = max(0, min(offset, text.length))
        let range = text.lineRange(for: NSRange(location: location, length: 0))
        return range.location..<NSMaxRange(range)
    }

    // MARK: Caret movement

    /// Maps a source offset to the closest display offset.
    public func displayOffset(forSource offset: Int,
                       affinity: TextAffinity = .trailing) -> Int? {
        text.document.map.displayOffset(for: offset, affinity: affinity)
    }

    /// Maps a display offset back to a source offset.
    public func sourceOffset(forDisplay offset: Int,
                      affinity: TextAffinity = .leading) -> Int {
        text.document.map.sourceOffset(for: offset, affinity: affinity)
    }

    public func isHiddenSourceOffset(_ offset: Int) -> Bool {
        text.document.map.isHiddenSourceOffset(offset)
    }

    /// Returns the next caret position in `direction` (−1 or +1).
    ///
    /// Inside `activeLine` the caret moves through literal source one UTF-16
    /// unit at a time. Outside it the caret moves through display positions,
    /// so collapsed markers are skipped and the caret never lands inside
    /// syntax that is not currently shown.
    public func nextSourceOffset(from offset: Int,
                          direction: Int,
                          activeLine: Range<Int>?) -> Int {
        guard direction != 0 else { return clamp(offset) }
        let step = direction > 0 ? 1 : -1
        let current = clamp(offset)

        if let activeLine,
           current >= activeLine.lowerBound,
           current <= activeLine.upperBound {
            let candidate = current + step
            if candidate >= activeLine.lowerBound, candidate <= activeLine.upperBound {
                return candidate
            }
        }

        let affinity: TextAffinity = step > 0 ? .trailing : .leading
        guard let display = displayOffset(forSource: current, affinity: affinity) else {
            return current
        }
        let target = max(0, min(display + step, displayLength))
        return sourceOffset(forDisplay: target, affinity: affinity)
    }

    private func clamp(_ offset: Int) -> Int {
        max(0, min(offset, sourceLength))
    }

    // MARK: Substitutions

    private static func makeSubstitutions(
        in document: RenderedDocument, startingAt offset: Int = 0
    ) -> [RenderedEditorSubstitution] {
        var result: [RenderedEditorSubstitution] = []
        let blocks = document.blocks
        let firstBlock = firstEndingAfter(offset, in: blocks) { $0.sourceRange }
        guard firstBlock < blocks.count else { return [] }
        let firstRun = firstEndingAfter(offset, in: blocks[firstBlock].runs) { $0.sourceRange }
        let start = min(offset, blocks[firstBlock].runs[firstRun].sourceRange.lowerBound)
        let source = document.source as NSString
        // Copy only the suffix being inspected. UTF16View.suffix preserves
        // exact code units, including a range boundary inside a surrogate pair;
        // going through NSString.substring would repair that spelling.
        // Preserve the UTF16View bulk-copy path for initial construction and
        // full invalidations; only a retained-prefix update needs a slice.
        let units = start == 0 ? Array(document.source.utf16)
            : Array(document.source.utf16.suffix(document.sourceLength - start))
        for block in blocks[firstBlock...] {
            let first = firstEndingAfter(offset, in: block.runs) { $0.sourceRange }
            for run in block.runs[first...]
            where isDisplaySubstitution(run, in: source, units: units, baseOffset: start) {
                result.append(RenderedEditorSubstitution(
                    sourceRange: run.sourceRange,
                    displayText: run.displayText,
                    role: run.role))
            }
        }
        return result
    }

    // MARK: Images

    /// Substitutions preserve the source range but show different glyphs.
    ///
    /// A display string longer than its source range cannot be represented by
    /// one visible source slot per display unit, so it keeps the source
    /// spelling. Line breaks and other control characters are excluded because
    /// hiding or substituting them would change the document's line structure.
    private static func isDisplaySubstitution(
        _ run: RenderedRun,
        in source: NSString,
        units: [UInt16], baseOffset: Int
    ) -> Bool {
        guard !run.displayText.isEmpty,
              run.role != .lineBreak,
              run.role != .softBreak else { return false }
        // Most runs show exactly their source. Prove that cheaply before the
        // scalar-category walk and canonical-equivalence comparison. The latter
        // must remain for nonidentical spellings (NFC/NFD, repaired surrogates).
        let relativeRange = (run.sourceRange.lowerBound - baseOffset)..<(run.sourceRange.upperBound - baseOffset)
        guard !units[relativeRange].elementsEqual(run.displayText.utf16),
              run.displayLength <= run.sourceRange.count,
              !run.displayText.unicodeScalars.contains(where: { scalar in
                  switch scalar.properties.generalCategory {
                  case .control, .lineSeparator, .paragraphSeparator, .format:
                      return true
                  default:
                      return false
                  }
              }) else { return false }
        let sourceText = source.substring(
            with: NSRange(location: run.sourceRange.lowerBound,
                          length: run.sourceRange.count))
        return sourceText != run.displayText
    }

    private static func makeImages(in document: RenderedDocument,
                                   startingAt offset: Int = 0) -> [RenderedEditorImage] {
        let source = document.source as NSString
        var result: [RenderedEditorImage] = []
        var seen = Set<Range<Int>>()

        let blocks = document.blocks
        let firstBlock = firstEndingAfter(offset, in: blocks) { $0.sourceRange }
        for block in blocks[firstBlock...] {
            let firstRun = firstEndingAfter(offset, in: block.runs) { $0.sourceRange }
            for run in block.runs[firstRun...] where run.attributes.isImage {
                guard let destination = run.attributes.linkDestination,
                      let sourceRange = imageSyntaxRange(
                        containing: run.sourceRange, in: source),
                      seen.insert(sourceRange).inserted else { continue }

                let syntax = source.substring(with: NSRange(
                    location: sourceRange.lowerBound, length: sourceRange.count))
                let line = source.lineRange(for: NSRange(
                    location: sourceRange.lowerBound, length: 0))
                let lineText = source.substring(with: line)
                let altText = run.role == .image ? "" : run.displayText

                result.append(RenderedEditorImage(
                    sourceRange: sourceRange,
                    destination: destination,
                    altText: altText,
                    isStandalone: lineText.trimmingCharacters(in: .whitespacesAndNewlines)
                        == syntax))
            }
        }
        return result.sorted { $0.sourceRange.lowerBound < $1.sourceRange.lowerBound }
    }

    /// The complete `![alt](destination)` range for an image run.
    ///
    /// The renderer reports the alt text (or the empty-alt placeholder) as the
    /// image run, with the brackets and destination in neighbouring hidden
    /// runs. Expanding from the run again keeps the projection untouched while
    /// still giving the host a range to draw over.
    private static func imageSyntaxRange(containing run: Range<Int>,
                                         in source: NSString) -> Range<Int>? {
        let length = source.length
        guard run.lowerBound <= length, run.upperBound <= length else { return nil }

        var lower = run.lowerBound
        if lower >= 2,
           source.substring(with: NSRange(location: lower - 2, length: 2)) == "![" {
            lower -= 2
        }
        guard lower + 1 < length,
              source.substring(with: NSRange(location: lower, length: 2)) == "![" else {
            return nil
        }

        // Find the closing bracket of the alt text. Starting at `lower + 2`
        // (rather than after the run) matters for empty alt text, where the
        // renderer's run can extend into the destination instead of covering
        // just the alt text.
        var index = lower + 2
        var bracketDepth = 0
        while index < length {
            let character = source.character(at: index)
            if character == 0x0A || character == 0x0D { return nil }
            if character == 0x5C {   // backslash escapes the next unit
                index += 2
                continue
            }
            if character == 0x5B {   // "["
                bracketDepth += 1
            } else if character == 0x5D {   // "]"
                if bracketDepth == 0 { break }
                bracketDepth -= 1
            }
            index += 1
        }
        guard index + 1 < length,
              source.character(at: index) == 0x5D,
              source.character(at: index + 1) == 0x28 else { return nil } // "("

        index += 2
        var depth = 1
        while index < length {
            let character = source.character(at: index)
            if character == 0x0A || character == 0x0D { return nil }
            if character == 0x5C {   // backslash escapes the next unit
                index += 2
                continue
            }
            if character == 0x28 { depth += 1 }
            if character == 0x29 {
                depth -= 1
                if depth == 0 { return lower..<(index + 1) }
            }
            index += 1
        }
        return nil
    }
}
