import ModEditCore
import AppKit
import CoreText
import RenderedText

/// The projection owns display-only state. Source edits reach it only after
/// TextKit has updated the document, so every range uses the current revision.
@MainActor
final class EditorRenderedProjection {
    private let model: EditorModel
    private let highlighting: EditorHighlightScheduler
    private var textView: NSTextView? { highlighting.textView }
    private var synchronizedGeneration: UInt64 { highlighting.synchronizedGeneration }
    private var theme: EditorTheme { renderedStyler.theme }

    init(model: EditorModel, highlighting: EditorHighlightScheduler) {
        self.model = model
        self.highlighting = highlighting
        renderedStyler = RenderedEditorStyler(theme: model.preferences.theme, tabSize: model.tabSize)
    }

    deinit { renderedTask?.cancel() }

    var renderedStyler: RenderedEditorStyler
    private let renderedImageCache = RenderedEditorImageCache()
    private var renderedTask: Task<Void, Never>?
    /// Rendered-editing state. The presentation is rebuilt only when the
    /// mode changes or the text changes outside this coordinator; ordinary
    /// edits apply incrementally.
    private var renderedModeActive = false
    private var renderedFormatID: String?
    private(set) var renderedPresentation: RenderedEditorPresentation?
    private var renderedGeneration: UInt64?
    private var lastRenderedActiveLine: Range<Int>?
    private var pendingRenderedRanges: [Range<Int>] = []
    var pendingRenderedFullPass = false
    var lastRenderedImageLines: [Range<Int>] = []
    private var substitutionGlyphCache: [SubstitutionGlyphKey: [CGGlyph]] = [:]

    private struct SubstitutionGlyphKey: Hashable {
        let text: String
        let fontName: String
        let pointSize: CGFloat
    }

    func updateInspection() {
        if model.inspectsProjection {
            if renderedPresentation == nil || renderedGeneration != synchronizedGeneration || renderedFormatID != model.format.id {
                renderedFormatID = model.format.id
                rebuildRenderedPresentation()
            }
            publishProjection()
        } else if !renderedModeActive {
            renderedPresentation = nil
            renderedGeneration = nil
        }
    }

    private func publishProjection() {
        guard model.inspectsProjection, let text = renderedPresentation?.text,
              let generation = renderedGeneration else { return }
        let format = model.format.id
        Task { @MainActor [weak model] in
            guard let model, model.inspectsProjection, model.format.id == format,
                  model.documentTextGeneration == generation else { return }
            model.projectionInspection.receive(text, format: format, revision: generation)
        }
    }

    func rebuildRenderedPresentation() {
        guard let storage = textView?.textStorage else {
            renderedPresentation = nil
            renderedGeneration = nil
            return
        }
        do {
            renderedPresentation = try RenderedEditorPresentation(source: storage.string, latex: model.format.id == "latex")
            renderedGeneration = synchronizedGeneration
            publishProjection()
            lastRenderedActiveLine = nil
            pendingRenderedRanges = []
            pendingRenderedFullPass = true
        } catch {
            renderedPresentation = nil
            renderedGeneration = nil
            assertionFailure("Rendered Markdown projection failed: \(error)")
        }
    }

    /// Keeps the projection in sync with one character edit. Applying the
    /// edit incrementally reuses unchanged blocks and avoids reparsing the
    /// whole document into fresh block identities.
    func observeRenderedEdit(oldRange: NSRange,
                                     replacement: String,
                                     textStorage: NSTextStorage) {
        guard let presentation = renderedPresentation,
              oldRange.location >= 0,
              oldRange.location + oldRange.length <= presentation.sourceLength else {
            rebuildRenderedPresentation()
            return
        }
        do {
            var updated = presentation
            try updated.apply(SourceEdit(
                range: oldRange.location..<(oldRange.location + oldRange.length),
                replacement: replacement))
            renderedPresentation = updated
            renderedGeneration = synchronizedGeneration
            publishProjection()

            let replacementLength = (replacement as NSString).length
            let delta = replacementLength - oldRange.length
            shiftPendingRenderedRanges(after: oldRange, delta: delta,
                                       limit: updated.sourceLength)
            let renderedIDs = updated.text.lastRenderedBlockIDs
            if !renderedIDs.isEmpty {
                for block in updated.text.document.blocks
                where renderedIDs.contains(block.id) {
                    pendingRenderedRanges.append(block.sourceRange)
                }
            }
            let editRange = clippedRange(
                oldRange.location..<(oldRange.location + replacementLength),
                to: updated.sourceLength)
            if !editRange.isEmpty {
                pendingRenderedRanges.append(editRange)
            }

            if let previousActive = lastRenderedActiveLine {
                if NSMaxRange(oldRange) <= previousActive.lowerBound {
                    lastRenderedActiveLine =
                        (previousActive.lowerBound + delta)..<(previousActive.upperBound + delta)
                } else if oldRange.location < previousActive.upperBound {
                    let newUpper = max(previousActive.lowerBound,
                                       previousActive.upperBound + delta)
                    lastRenderedActiveLine = clippedRange(
                        previousActive.lowerBound..<newUpper,
                        to: updated.sourceLength)
                }
            }
        } catch {
            rebuildRenderedPresentation()
        }
    }

    private func shiftPendingRenderedRanges(after oldRange: NSRange,
                                            delta: Int,
                                            limit: Int) {
        guard !pendingRenderedRanges.isEmpty else { return }
        let oldEnd = NSMaxRange(oldRange)
        pendingRenderedRanges = pendingRenderedRanges.compactMap { range in
            let shifted: Range<Int>
            if range.upperBound <= oldRange.location {
                shifted = range
            } else if range.lowerBound >= oldEnd {
                shifted = (range.lowerBound + delta)..<(range.upperBound + delta)
            } else {
                let lower = min(range.lowerBound, oldRange.location)
                let upper = max(lower, range.upperBound + delta)
                shifted = lower..<upper
            }
            let clipped = clippedRange(shifted, to: limit)
            return clipped.isEmpty ? nil : clipped
        }
    }

    func scheduleRenderedProjection(full: Bool, delay: Duration) {
        renderedTask?.cancel()
        renderedTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            await Task.yield()
            guard !Task.isCancelled else { return }
            self?.applyRenderedProjection(full: full)
        }
    }

    /// Applies the current presentation to text-storage attributes.
    ///
    /// `full` restyles the whole document. Otherwise only the previous and
    /// current caret lines are reset, which is what makes moving the caret
    /// through rendered text cheap.
    func applyRenderedProjection(full: Bool) {
        guard model.isRenderedEditingActive,
              let textView,
              let storage = textView.textStorage else { return }

        if renderedPresentation == nil || renderedGeneration != synchronizedGeneration {
            rebuildRenderedPresentation()
        }
        guard let presentation = renderedPresentation,
              presentation.sourceLength == storage.length else {
            resetRenderedImageLines(in: storage)
            if let editor = textView as? EditorNSTextView {
                editor.renderedImages = []
            }
            return
        }
        if textView.hasMarkedText() {
            scheduleRenderedProjection(full: full, delay: .milliseconds(80))
            return
        }
        guard storage.length > 0 else {
            lastRenderedActiveLine = nil
            resetRenderedImageLines(in: storage)
            (textView as? EditorNSTextView)?.renderedImages = []
            return
        }

        let activeLine = activeLineRange(in: textView)
        let isFull = full || pendingRenderedFullPass || lastRenderedActiveLine == nil
        let dirtyRanges = pendingRenderedRanges
        pendingRenderedRanges = []
        pendingRenderedFullPass = false

        let ranges: [Range<Int>]
        if isFull {
            ranges = [0..<storage.length]
        } else {
            var combined = dirtyRanges
            if let old = lastRenderedActiveLine, old != activeLine {
                if old.overlaps(activeLine) {
                    let lower = min(old.lowerBound, activeLine.lowerBound)
                    let upper = max(old.upperBound, activeLine.upperBound)
                    combined.append(lower..<upper)
                } else {
                    combined.append(old)
                    combined.append(activeLine)
                }
            }
            ranges = Self.mergedRanges(combined)
        }

        let source = storage.mutableString
        for range in ranges {
            let clipped = clippedRange(range, to: storage.length)
            guard !clipped.isEmpty else { continue }
            applyRenderedStyles(presentation: presentation,
                                to: storage,
                                in: clipped,
                                activeLine: activeLine,
                                source: source)
        }

        // Image attachments change line height and clear the source
        // colour. Do this before the caret-line highlighting, so an image
        // line that just became active does not lose its syntax colours.
        let imageLines = updateRenderedImages(
            presentation: presentation, activeLine: activeLine, in: textView)

        if activeLine.lowerBound < activeLine.upperBound {
            highlighting.currentHighlighter()?.apply(
                to: storage,
                in: NSRange(location: activeLine.lowerBound,
                            length: activeLine.count))
        }
        textView.typingAttributes = theme.baseAttributes
        lastRenderedActiveLine = activeLine

        for range in ranges {
            invalidateRenderedGlyphs(in: range)
        }
        for range in imageLines {
            invalidateRenderedGlyphs(in: range)
        }
    }

    /// Loads standalone images and reserves their line height. Returns the
    /// line ranges whose layout attributes changed.
    @discardableResult
    private func updateRenderedImages(presentation: RenderedEditorPresentation,
                                      activeLine: Range<Int>,
                                      in textView: NSTextView) -> [Range<Int>] {
        guard let storage = textView.textStorage,
              let editor = textView as? EditorNSTextView else { return [] }
        let oldLines = lastRenderedImageLines
        resetRenderedImageLines(in: storage)

        guard model.isRenderedEditingActive else {
            editor.renderedImages = []
            return oldLines
        }
        renderedImageCache.setBaseURL(model.resourceBaseURL)
        let loaded = renderedImageCache.loadImages(for: presentation.images)
        guard !loaded.isEmpty else {
            editor.renderedImages = []
            return oldLines
        }

        let availableWidth = max(0, (textView.textContainer?.containerSize.width
            ?? textView.bounds.width) - textView.textContainerInset.width * 2)
        var attachments: [EditorNSTextView.RenderedImageAttachment] = []
        var newLines: [Range<Int>] = []

        for item in loaded {
            let line = presentation.lineRange(containing: item.sourceRange.lowerBound)
            guard !activeLine.overlaps(line) else { continue }
            let clipped = clippedRange(line, to: storage.length)
            guard !clipped.isEmpty else { continue }
            let imageSize = item.image.size
            let displaySize = EditorNSTextView.displaySize(
                for: imageSize, availableWidth: availableWidth)
            guard displaySize.width > 0, displaySize.height > 0 else { continue }

            let paragraph = NSMutableParagraphStyle()
            paragraph.minimumLineHeight =
                EditorNSTextView.reservedImageHeight(for: displaySize)
            storage.addAttributes([
                .foregroundColor: NSColor.clear,
                .paragraphStyle: paragraph,
            ], range: NSRange(location: clipped.lowerBound,
                              length: clipped.count))
            attachments.append(.init(
                sourceRange: item.sourceRange,
                lineRange: clipped,
                image: item.image,
                displaySize: displaySize))
            newLines.append(clipped)
        }

        lastRenderedImageLines = newLines
        editor.renderedImages = attachments
        return oldLines + newLines
    }

    /// Restores the base attributes on lines whose height or colour was
    /// changed for an image attachment.
    private func resetRenderedImageLines(in storage: NSTextStorage) {
        guard !lastRenderedImageLines.isEmpty else { return }
        for line in lastRenderedImageLines {
            let clipped = clippedRange(line, to: storage.length)
            guard !clipped.isEmpty else { continue }
            storage.setAttributes(
                theme.baseAttributes,
                range: NSRange(location: clipped.lowerBound, length: clipped.count))
        }
        lastRenderedImageLines = []
    }

    private func clippedRange(_ range: Range<Int>, to length: Int) -> Range<Int> {
        let lower = max(0, min(range.lowerBound, length))
        let upper = max(lower, min(range.upperBound, length))
        return lower..<upper
    }

    private static func mergedRanges(_ ranges: [Range<Int>]) -> [Range<Int>] {
        let sorted = ranges.filter { !$0.isEmpty }.sorted {
            ($0.lowerBound, $0.upperBound) < ($1.lowerBound, $1.upperBound)
        }
        var merged: [Range<Int>] = []
        for range in sorted {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    private func invalidateRenderedGlyphs(in range: Range<Int>) {
        guard !range.isEmpty,
              let layoutManager = textView?.layoutManager else { return }
        let characterRange = NSRange(location: range.lowerBound,
                                     length: range.count)
        layoutManager.invalidateGlyphs(
            forCharacterRange: characterRange,
            changeInLength: 0,
            actualCharacterRange: nil)
        layoutManager.invalidateLayout(
            forCharacterRange: characterRange,
            actualCharacterRange: nil)
    }

    // MARK: Rendered glyph substitution

    /// Replaces source glyphs with their rendered spelling without touching
    /// text storage. Each display unit occupies the source slot it replaces;
    /// extra source slots become null glyphs, so layout width equals the
    /// projection's display width while offsets, undo and saving stay tied
    /// to the source.
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes charIndexes: UnsafePointer<Int>,
        font aFont: NSFont,
        forGlyphRange glyphRange: NSRange
    ) -> Int {
        guard model.isRenderedEditingActive,
              let presentation = renderedPresentation,
              !presentation.substitutions.isEmpty,
              let storage = layoutManager.textStorage,
              presentation.sourceLength == storage.length,
              glyphRange.length > 0 else { return 0 }

        var modifiedGlyphs = Array(UnsafeBufferPointer(
            start: glyphs, count: glyphRange.length))
        var modifiedProperties = Array(UnsafeBufferPointer(
            start: props, count: glyphRange.length))
        var changed = false

        for index in 0..<glyphRange.length {
            let characterIndex = charIndexes[index]
            guard let substitution = presentation.substitution(at: characterIndex),
                  !(lastRenderedActiveLine?.overlaps(substitution.sourceRange) ?? false),
                  let displayGlyphs = displayGlyphs(
                    for: substitution.displayText, font: aFont) else { continue }

            let offset = characterIndex - substitution.sourceRange.lowerBound
            if offset < displayGlyphs.count {
                modifiedGlyphs[index] = displayGlyphs[offset]
                modifiedProperties[index].remove(.null)
            } else {
                modifiedGlyphs[index] = 0
                modifiedProperties[index] = .null
            }
            changed = true
        }

        guard changed else { return 0 }
        modifiedGlyphs.withUnsafeBufferPointer { glyphBuffer in
            modifiedProperties.withUnsafeBufferPointer { propertyBuffer in
                layoutManager.setGlyphs(
                    glyphBuffer.baseAddress!,
                    properties: propertyBuffer.baseAddress!,
                    characterIndexes: charIndexes,
                    font: aFont,
                    forGlyphRange: glyphRange)
            }
        }
        return glyphRange.length
    }

    /// Glyphs for a display string in the font the layout manager is using.
    ///
    /// Fonts without every glyph keep the source spelling instead of
    /// drawing a missing-glyph box. Surrogate pairs and combining sequences
    /// are left alone because one source slot cannot represent them
    /// reliably.
    private func displayGlyphs(for text: String, font: NSFont) -> [CGGlyph]? {
        let key = SubstitutionGlyphKey(
            text: text, fontName: font.fontName, pointSize: font.pointSize)
        if let cached = substitutionGlyphCache[key] {
            return cached.isEmpty ? nil : cached
        }

        let units = Array(text.utf16)
        guard !units.isEmpty,
              units.count == text.unicodeScalars.count else {
            substitutionGlyphCache[key] = []
            return nil
        }
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        let ctFont = font as CTFont
        let found = units.withUnsafeBufferPointer { characters in
            glyphs.withUnsafeMutableBufferPointer { buffer in
                CTFontGetGlyphsForCharacters(
                    ctFont, characters.baseAddress!, buffer.baseAddress!,
                    units.count)
            }
        }
        guard found, !glyphs.contains(0) else {
            substitutionGlyphCache[key] = []
            return nil
        }
        substitutionGlyphCache[key] = glyphs
        return glyphs
    }

    private func applyRenderedStyles(presentation: RenderedEditorPresentation,
                                     to storage: NSTextStorage,
                                     in range: Range<Int>,
                                     activeLine: Range<Int>,
                                     source: NSString) {
        let spans = presentation.spans(intersecting: range, activeLine: activeLine)
        storage.beginEditing()
        storage.setAttributes(
            theme.baseAttributes,
            range: NSRange(location: range.lowerBound, length: range.count))
        renderedStyler.apply(spans: spans,
                             to: storage,
                             clippedTo: range,
                             source: source)
        storage.endEditing()
    }

    /// Re-renders when the caret (or a selection endpoint) moves to another
    /// line, revealing that line's markup and collapsing the previous one.
    func renderedSelectionDidChange() {
        guard model.isRenderedEditingActive,
              renderedPresentation != nil,
              let textView,
              !textView.hasMarkedText() else { return }
        let active = activeLineRange(in: textView)
        guard active != lastRenderedActiveLine else { return }
        applyRenderedProjection(full: false)
    }

    private func activeLineRange(in textView: NSTextView) -> Range<Int> {
        guard let storage = textView.textStorage else { return 0..<0 }
        let length = storage.length
        let location = min(max(textView.selectedRange().location, 0), length)
        let line = storage.mutableString.lineRange(
            for: NSRange(location: location, length: 0))
        return line.location..<NSMaxRange(line)
    }

    /// Moves the caret through display positions outside the active line.
    /// Returns `false` when the caller should fall back to AppKit.
    func moveRenderedCaret(in textView: NSTextView,
                                   direction: Int,
                                   extending: Bool) -> Bool {
        guard model.isRenderedEditingActive,
              let storage = textView.textStorage,
              let presentation = renderedPresentation,
              presentation.sourceLength == storage.length,
              presentation.sourceLength > 0 else { return false }

        let length = storage.length
        let location = min(max(textView.selectedRange().location, 0), length)
        let selectionLength = min(max(textView.selectedRange().length, 0),
                                  length - location)
        let current = NSRange(location: location, length: selectionLength)
        let activeLine = activeLineRange(in: textView)

        let next: NSRange
        if extending {
            if current.length == 0 {
                let target = presentation.nextSourceOffset(
                    from: current.location, direction: direction,
                    activeLine: activeLine)
                if direction < 0 {
                    next = NSRange(location: target,
                                   length: max(0, current.location - target))
                } else {
                    next = NSRange(location: current.location,
                                   length: max(0, target - current.location))
                }
            } else if direction < 0 {
                let target = presentation.nextSourceOffset(
                    from: current.location, direction: -1,
                    activeLine: activeLine)
                next = NSRange(location: target,
                               length: max(0, NSMaxRange(current) - target))
            } else {
                let upper = NSMaxRange(current)
                let target = presentation.nextSourceOffset(
                    from: upper, direction: 1, activeLine: activeLine)
                next = NSRange(location: current.location,
                               length: max(0, target - current.location))
            }
        } else if current.length > 0 {
            next = direction < 0
                ? NSRange(location: current.location, length: 0)
                : NSRange(location: NSMaxRange(current), length: 0)
        } else {
            let target = presentation.nextSourceOffset(
                from: current.location, direction: direction,
                activeLine: activeLine)
            next = NSRange(location: target, length: 0)
        }

        guard next != current else { return true }
        textView.setSelectedRange(next)
        textView.scrollRangeToVisible(next)
        return true
    }
    // MARK: Rendered editing

    /// Starts, stops or refreshes live rendered editing after a model
    /// change. The expensive full-document pass is always deferred; mode
    /// changes happen while SwiftUI is updating the view.
    func updateRenderedEditingMode() {
        let active = model.isRenderedEditingActive
        if active {
            let length = textView?.textStorage?.length ?? 0
            if !renderedModeActive || renderedFormatID != model.format.id {
                renderedFormatID = model.format.id
                renderedModeActive = true
                highlighting.cancel()
                rebuildRenderedPresentation()
                scheduleRenderedProjection(full: true, delay: .zero)
            } else if renderedPresentation == nil
                        || renderedGeneration != synchronizedGeneration
                        || renderedPresentation?.sourceLength != length {
                rebuildRenderedPresentation()
                scheduleRenderedProjection(full: true, delay: .zero)
            }
        } else if renderedModeActive {
            renderedModeActive = false
            renderedPresentation = nil
            renderedGeneration = nil
            lastRenderedActiveLine = nil
            pendingRenderedRanges = []
            pendingRenderedFullPass = false
            renderedTask?.cancel()
            highlighting.invalidateText()
            // Image line heights and cleared text colour must not leak into
            // source mode.
            if let storage = textView?.textStorage {
                resetRenderedImageLines(in: storage)
            }
            if let editor = textView as? EditorNSTextView {
                editor.renderedImages = []
            }
            // Substituted glyphs must return to their source spelling.
            let length = textView?.textStorage?.length ?? 0
            invalidateRenderedGlyphs(in: 0..<length)
            // Let `modelDidChange` start a source-highlighting pass for the
            // plain presentation.
            highlighting.cancel()
        }
    }

}
