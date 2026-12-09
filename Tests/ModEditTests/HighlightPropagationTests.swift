import AppKit
import Testing
@testable import ModEditCore
@testable import ModEditAppKit

/// A local pass re-colours the dirty lines. When an edit changes multiline
/// state (opening or closing a Markdown fence, an HTML comment) every line
/// after it is wrong until the state matches its old value again. These tests
/// pin that the highlighter carries the change forward, stops as soon as it
/// can, and always ends up identical to highlighting the final text from
/// scratch.
@MainActor
@Suite("Highlight propagation")
struct HighlightPropagationTests {
    enum Flavor {
        case markdown, html

        @MainActor
        func makeHighlighter() throws -> StorageHighlighter {
            switch self {
            case .markdown:
                try StorageHighlighter(rules: MarkdownFormat().highlightRules,
                                       scanner: MarkdownScanner(), theme: EditorTheme())
            case .html:
                try StorageHighlighter(rules: HTMLFormat().highlightRules,
                                       scanner: HTMLScanner(), theme: EditorTheme())
            }
        }
    }

    // MARK: Helpers

    /// Highlights `storage` the way a full-document pass does.
    private func fullPass(_ highlighter: StorageHighlighter, _ storage: NSTextStorage) {
        let text = storage.mutableString
        var state = Tokenizer.State()
        var start = 0
        while start < text.length {
            let line = text.lineRange(for: NSRange(location: start, length: 0))
            highlighter.apply(to: storage,
                              in: NSRange(location: start, length: NSMaxRange(line) - start),
                              state: &state)
            start = NSMaxRange(line)
        }
    }

    /// The colour of every visible character, which is how a token kind shows
    /// up. Whitespace is skipped: some rules start with `\s*`, so which kind
    /// a newline gets depends on where a chunk started, and it is invisible.
    private func colors(_ storage: NSTextStorage) -> [[CGFloat]?] {
        let text = storage.mutableString
        // Every character of a kind shares one NSColor, so resolve each once.
        var resolved: [ObjectIdentifier: [CGFloat]] = [:]
        return (0..<storage.length).map { index in
            guard !isWhitespace(text.character(at: index)),
                  let color = storage.attribute(.foregroundColor, at: index,
                                                effectiveRange: nil) as? NSColor
            else { return nil }
            if let known = resolved[ObjectIdentifier(color)] { return known }
            let components = components(of: color)
            resolved[ObjectIdentifier(color)] = components
            return components
        }
    }

    private func isWhitespace(_ unit: unichar) -> Bool {
        unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D
    }

    /// Adaptive colours resolved under a fixed light appearance, so the
    /// comparison does not depend on the system appearance of the test run.
    private func components(of color: NSColor) -> [CGFloat] {
        #if os(macOS)
        var result: [CGFloat] = []
        NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance {
            let srgb = color.usingColorSpace(.sRGB) ?? color
            result = [srgb.redComponent, srgb.greenComponent, srgb.blueComponent, srgb.alphaComponent]
        }
        return result
        #else
        return [CGFloat(color.hash)]
        #endif
    }

    private func firstMismatch(_ storage: NSTextStorage, _ flavor: Flavor) throws -> Int? {
        let reference = NSTextStorage(string: storage.string)
        fullPass(try flavor.makeHighlighter(), reference)
        let actual = colors(storage)
        let expected = colors(reference)
        for index in 0..<actual.count where !same(actual[index], expected[index]) {
            return index
        }
        return nil
    }

    private func same(_ lhs: [CGFloat]?, _ rhs: [CGFloat]?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): true
        case let (lhs?, rhs?): lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { abs($0 - $1) < 0.001 }
        default: false
        }
    }

    /// An edit the way the text-storage delegate reports it, followed by the
    /// debounced local pass. Propagation is left to the caller.
    private func edit(_ storage: NSTextStorage, _ highlighter: StorageHighlighter,
                      replacing range: NSRange, with replacement: String) {
        let newLength = (replacement as NSString).length
        storage.replaceCharacters(in: range, with: replacement)
        let edited = NSRange(location: range.location, length: newLength)
        highlighter.noteEdit(editedRange: edited, changeInLength: newLength - range.length)
        highlighter.apply(to: storage, in: edited)
    }

    private func finishPropagation(_ highlighter: StorageHighlighter, _ storage: NSTextStorage,
                                   budget: Int = Tokenizer.propagationChunk) {
        while highlighter.propagate(in: storage, budget: budget) {}
    }

    /// Prose with a fenced block near the end; long enough to have interior
    /// snapshots (they are `Checkpoints.spacing` apart).
    private func longMarkdown() -> String {
        let prose = (0..<2_500).map { "line \($0) with *some* text and a [link](x)\n" }.joined()
        return prose + "```swift\nlet value = 1\n# not a heading\n```\n"
            + (0..<500).map { "after \($0) **strong**\n" }.joined()
    }

    // MARK: Tests

    @Test func openingAFenceRecoloursEverythingUntilItCloses() throws {
        let storage = NSTextStorage(string: longMarkdown())
        let highlighter = try Flavor.markdown.makeHighlighter()
        fullPass(highlighter, storage)
        #expect(try firstMismatch(storage, .markdown) == nil)

        // A new opener on line 3 pairs with the existing opener, so the old
        // fenced block becomes prose and the closing fence opens a new block
        // that runs to the end of the document.
        let at = (storage.string as NSString).range(of: "line 3 ").location
        edit(storage, highlighter, replacing: NSRange(location: at, length: 0), with: "```\n")
        #expect(highlighter.unverifiedFrom != nil)
        finishPropagation(highlighter, storage)

        #expect(highlighter.unverifiedFrom == nil)
        #expect(try firstMismatch(storage, .markdown) == nil)
    }

    @Test func closingAFenceRecoloursEverythingUntilStateMatches() throws {
        let storage = NSTextStorage(string: longMarkdown())
        let highlighter = try Flavor.markdown.makeHighlighter()
        fullPass(highlighter, storage)

        // Removing the opener turns the block's interior into prose.
        let opener = (storage.string as NSString).range(of: "```swift\n")
        edit(storage, highlighter, replacing: opener, with: "")
        finishPropagation(highlighter, storage)
        #expect(try firstMismatch(storage, .markdown) == nil)
    }

    @Test func typingInProseStopsAtTheNextSnapshot() throws {
        let storage = NSTextStorage(string: longMarkdown())
        let highlighter = try Flavor.markdown.makeHighlighter()
        fullPass(highlighter, storage)

        // First edit on a line nothing has compared against yet: it is
        // re-highlighted up to the next snapshot, and no further.
        let at = (storage.string as NSString).range(of: "line 1200 ").location
        edit(storage, highlighter, replacing: NSRange(location: at, length: 0), with: "x")
        finishPropagation(highlighter, storage)
        #expect(highlighter.lastPropagationLength <= 2 * Tokenizer.Checkpoints.spacing)
        #expect(highlighter.unverifiedFrom == nil)

        // The state at the end of that line is now a verified snapshot, so
        // the next edit there finds nothing to carry forward.
        edit(storage, highlighter, replacing: NSRange(location: at, length: 0), with: "y")
        finishPropagation(highlighter, storage)
        #expect(highlighter.lastPropagationLength == 0)
        #expect(try firstMismatch(storage, .markdown) == nil)
    }

    @Test func typingInsideAFenceStopsAtTheNextSnapshot() throws {
        let storage = NSTextStorage(string: longMarkdown())
        let highlighter = try Flavor.markdown.makeHighlighter()
        fullPass(highlighter, storage)

        let at = (storage.string as NSString).range(of: "let value").location
        edit(storage, highlighter, replacing: NSRange(location: at, length: 0), with: "var ")
        finishPropagation(highlighter, storage)
        edit(storage, highlighter, replacing: NSRange(location: at, length: 0), with: "z")
        finishPropagation(highlighter, storage)
        #expect(highlighter.lastPropagationLength == 0)
        #expect(try firstMismatch(storage, .markdown) == nil)
    }

    @Test func aSmallBudgetStillConverges() throws {
        let storage = NSTextStorage(string: longMarkdown())
        let highlighter = try Flavor.markdown.makeHighlighter()
        fullPass(highlighter, storage)

        let at = (storage.string as NSString).range(of: "line 3 ").location
        edit(storage, highlighter, replacing: NSRange(location: at, length: 0), with: "```\n")
        var steps = 0
        while highlighter.propagate(in: storage, budget: 500) { steps += 1 }
        #expect(steps > 10)
        #expect(try firstMismatch(storage, .markdown) == nil)
    }

    @Test func aDocumentWithoutAFullPassStillConverges() throws {
        // No snapshots exist, so nothing to compare with: the pass runs to
        // the end of the document.
        let storage = NSTextStorage(string: "a\nb\n```\nc\n```\nd\n")
        let highlighter = try Flavor.markdown.makeHighlighter()
        edit(storage, highlighter, replacing: NSRange(location: 0, length: 0), with: "```\n")
        finishPropagation(highlighter, storage)
        #expect(try firstMismatch(storage, .markdown) == nil)
    }

    @Test func htmlCommentsPropagate() throws {
        let body = (0..<2_000).map { "<p title=\"t\">row \($0)</p>\n" }.joined()
        let storage = NSTextStorage(string: body + "<!-- one -->\n" + body)
        let highlighter = try Flavor.html.makeHighlighter()
        fullPass(highlighter, storage)

        let at = (storage.string as NSString).range(of: "row 3<").location
        edit(storage, highlighter, replacing: NSRange(location: at, length: 0), with: "<!--")
        finishPropagation(highlighter, storage)
        #expect(try firstMismatch(storage, .html) == nil)
    }

    /// Random edits, with propagation sometimes interrupted by the next edit
    /// (as when typing continues during a long carry-forward), must always
    /// match a from-scratch highlight once propagation finishes.
    @Test(arguments: [Flavor.markdown, Flavor.html])
    func randomEditsMatchAFreshHighlight(flavor: Flavor) async throws {
        let fragments: [String]
        switch flavor {
        case .markdown:
            fragments = ["```\n", "```", "`", "\n", "\n\n", "text ", "# heading\n", "**b**", "> q\n", "- item\n"]
        case .html:
            fragments = ["<!--", "-->", "<", ">", "\"", "<p ", "title=\"x\"", "\n", "text ", "</p>\n"]
        }
        var seed: UInt64 = 0xC0FF_EE15_BADD_CAFE
        func next(_ bound: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(bound))
        }

        for round in 0..<3 {
            // Large enough to have interior snapshots.
            var initial = ""
            while (initial as NSString).length < 80_000 {
                initial += fragments[next(fragments.count)] + (next(4) == 0 ? "\n" : " filler words here ")
            }
            let storage = NSTextStorage(string: initial)
            let highlighter = try flavor.makeHighlighter()
            fullPass(highlighter, storage)

            for step in 0..<20 {
                // One comparison scans 80,000 UTF-16 units on the main actor.
                // Let AppKit and the live window tests deliver events between edits.
                await Task.yield()
                let length = storage.length
                let lower = next(length + 1)
                let upper = min(length, lower + (next(3) == 0 ? next(8) : 0))
                let replacement = next(4) == 0 ? "" : fragments[next(fragments.count)]
                edit(storage, highlighter,
                     replacing: NSRange(location: lower, length: upper - lower), with: replacement)

                if next(3) == 0 {
                    // Interrupted: one small step, then the next edit arrives.
                    highlighter.propagate(in: storage, budget: 700)
                    continue
                }
                finishPropagation(highlighter, storage, budget: next(2) == 0 ? 4_000 : Tokenizer.propagationChunk)
                let mismatch = try firstMismatch(storage, flavor)
                #expect(mismatch == nil, "\(flavor) round \(round) step \(step): first difference at \(mismatch ?? -1)")
                if mismatch != nil { return }
            }
        }
    }
}
