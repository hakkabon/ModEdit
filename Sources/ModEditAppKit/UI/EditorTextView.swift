import ModEditCore
import SwiftUI
import AppKit
import CoreText
import Combine
import PL0Language

/// SwiftUI wrapper around an AppKit `NSTextView`.
struct EditorTextView: NSViewRepresentable {
    @ObservedObject var model: EditorModel
    @ObservedObject private var preferences: EditorPreferences

    init(model: EditorModel) {
        _model = ObservedObject(wrappedValue: model)
        _preferences = ObservedObject(wrappedValue: model.preferences)
    }

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder

        let textView = EditorNSTextView(frame: .zero)
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.isRichText = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true

        // This is a source editor: never "fix" the user's characters.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false

        let theme = context.coordinator.theme
        textView.drawsBackground = true
        textView.backgroundColor = theme.backgroundColor
        textView.currentLineColor = theme.currentLineColor
        textView.insertionPointColor = theme.insertionPointColor
        textView.font = theme.baseFont
        let paragraphStyle = NSMutableParagraphStyle()
        let spaceWidth = theme.baseFont.maximumAdvancement.width
        paragraphStyle.defaultTabInterval = spaceWidth * CGFloat(model.tabSize)
        paragraphStyle.tabStops = []
        textView.defaultParagraphStyle = paragraphStyle
        textView.textContainerInset = NSSize(width: 10, height: 12)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                  height: CGFloat.greatestFiniteMagnitude)

        // Load before constructing the gutter so it starts from the opened
        // document's text and line count rather than an empty text view.
        textView.string = model.textSnapshot()
        scrollView.documentView = textView
        let ruler = LineNumberRulerView(textView: textView,
                                        scrollView: scrollView,
                                        lineSource: model,
                                        theme: theme)
        scrollView.verticalRulerView = ruler
        ruler.refreshLineCount()
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true

        // Order matters: load the text *before* attaching the storage delegate.
        // Otherwise the initial load is reported as one giant edit and the
        // whole document is highlighted synchronously, freezing large files.
        // The coordinator instead runs a chunked, cancellable pass.
        context.coordinator.attach(to: textView)
        context.coordinator.applyPreferences(in: scrollView)
        context.coordinator.modelDidChange()
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.applyPreferences(in: scrollView)
        // Synchronize first: the ruler must read the new text, not the old one.
        context.coordinator.synchronizeFromDocumentIfNeeded()
        (scrollView.verticalRulerView as? LineNumberRulerView)?.refreshLineCount()
        context.coordinator.modelDidChange()
    }
}

extension EditorTextView {
    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate,
                             @preconcurrency NSLayoutManagerDelegate,
                             @preconcurrency NSTextStorageDelegate {
        private let model: EditorModel
        private weak var textView: NSTextView?
        private(set) var theme: EditorTheme
        private let highlighting: EditorHighlightScheduler
        private let projection: EditorRenderedProjection
        /// Settings last copied into AppKit. `nil` until the first view update.
        private var appliedSettings: EditorSettings?

        private var synchronizedGeneration: UInt64 {
            get { highlighting.synchronizedGeneration }
            set { highlighting.synchronizedGeneration = newValue }
        }
        private var isSynchronizing = false
        private var isProcessingCharacterEdit = false
        private var displayedVisualization: PL0EditorVisualization?
        private var viewportObservation: AnyCancellable?
        private var handledRevealID: UInt64 = 0
        private var handledScrollID: UInt64 = 0
        private var handledReplacementID: UInt64 = 0

        init(model: EditorModel) {
            self.model = model
            let theme = model.preferences.theme
            self.theme = theme
            self.highlighting = EditorHighlightScheduler(model: model)
            self.projection = EditorRenderedProjection(model: model, highlighting: highlighting)
            super.init()
        }

        /// Copies appearance, font and wrapping changes into the live view.
        ///
        /// Font and size changes invalidate cached scanner/styler state and
        /// re-highlight through the normal chunked or rendered path. Wrapping
        /// changes only adjust the text container, so they leave attributes
        /// alone.
        func applyPreferences(in scrollView: NSScrollView) {
            let settings = model.preferences.settings
            let previous = appliedSettings
            guard settings != previous else { return }
            appliedSettings = settings

            let newTheme = model.preferences.theme
            let fontsChanged = previous.map {
                $0.fontFamily != settings.fontFamily
                    || $0.fontSize != settings.fontSize
            } ?? false
            theme = newTheme
            if fontsChanged {
                projection.renderedStyler = RenderedEditorStyler(theme: newTheme,
                                                      tabSize: model.tabSize)
                highlighting.invalidateTheme()
            }

            if let textView {
                textView.font = newTheme.baseFont
                textView.backgroundColor = newTheme.backgroundColor
                (textView as? EditorNSTextView)?.currentLineColor =
                    newTheme.currentLineColor
                textView.insertionPointColor = newTheme.insertionPointColor
                textView.typingAttributes = newTheme.baseAttributes
                let paragraph = NSMutableParagraphStyle()
                paragraph.defaultTabInterval =
                    newTheme.baseFont.maximumAdvancement.width
                        * CGFloat(model.tabSize)
                paragraph.tabStops = []
                textView.defaultParagraphStyle = paragraph
                (textView as? EditorNSTextView)?.renderedImageBackgroundColor =
                    newTheme.backgroundColor
                EditorSoftWrap.apply(settings.softWrap, to: textView,
                                     in: scrollView)
                textView.needsDisplay = true
            }
            scrollView.backgroundColor = newTheme.backgroundColor
            (scrollView.verticalRulerView as? LineNumberRulerView)?
                .setTheme(newTheme)

            guard fontsChanged else { return }
            highlighting.cancel()
            if model.isRenderedEditingActive {
                projection.scheduleRenderedProjection(full: true, delay: .zero)
            } else {
                highlighting.highlightWholeDocument()
            }
        }

        func attach(to textView: NSTextView) {
            self.textView = textView
            highlighting.textView = textView
            synchronizedGeneration = model.documentTextGeneration
            textView.delegate = self
            textView.textStorage?.delegate = self
            textView.layoutManager?.delegate = self
            if let editor = textView as? EditorNSTextView {
                editor.renderedImageBackgroundColor = theme.backgroundColor
                editor.renderedNavigation = { [weak self, weak textView] direction, extending in
                    guard let self, let textView else { return false }
                    return self.projection.moveRenderedCaret(
                        in: textView, direction: direction, extending: extending)
                }
            }
            if let clip = textView.enclosingScrollView?.contentView {
                clip.postsBoundsChangedNotifications = true
                viewportObservation = NotificationCenter.default.publisher(
                    for: NSView.boundsDidChangeNotification, object: clip)
                    .sink { [weak self] _ in
                        Task { @MainActor [weak self] in self?.updateViewportLocation() }
                    }
            }
            Task { @MainActor [weak self] in self?.updateViewportLocation() }
            updateCursorLocation()
        }

        /// Map the first visible glyph back to the original source. TextKit's
        /// character indices remain source coordinates in rendered-editing mode.
        func updateViewportLocation() {
            guard model.format.id == "latex", model.canUseRenderedEditing, let textView,
                  let layout = textView.layoutManager, let container = textView.textContainer else { return }
            let origin = textView.textContainerOrigin
            let visible = textView.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
            let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
            let offset = glyphs.location < layout.numberOfGlyphs
                ? layout.characterIndexForGlyph(at: glyphs.location) : (textView.textStorage?.length ?? 0)
            model.updateVisibleSourceOffset(offset)
        }

        /// Pulls replacements such as Revert to Saved into the AppKit view.
        /// Edits originating in this view update `synchronizedGeneration`
        /// immediately and therefore do not cause a full-string comparison.
        func synchronizeFromDocumentIfNeeded() {
            guard let textView else { return }
            let generation = model.documentTextGeneration
            guard generation != synchronizedGeneration else { return }
            clearParserVisualization()
            isSynchronizing = true
            textView.string = model.textSnapshot()
            synchronizedGeneration = generation
            isSynchronizing = false
            // A revert replaces every source offset held by the scanner.
            highlighting.invalidateText()
            projection.lastRenderedImageLines = []
            (textView as? EditorNSTextView)?.renderedImages = []
            // Do not publish model state from inside `updateNSView`; refresh
            // after the current view update has finished.
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.model.refreshAfterExternalChange()
                self.updateCursorLocation()
            }
            if model.isRenderedEditingActive {
                projection.rebuildRenderedPresentation()
                projection.scheduleRenderedProjection(full: true, delay: .zero)
            } else {
                highlighting.highlightWholeDocument()
            }
        }

        /// Called from `updateNSView`; starts a full pass when the format changed.
        private var displayedFolds: [NSRange] = []

        private func refreshFolding() {
            guard displayedFolds != model.foldedSourceRanges, let textView,
                  let layout = textView.layoutManager else { return }
            displayedFolds = model.foldedSourceRanges
            if let editor = textView as? EditorNSTextView {
                editor.foldedSourceRanges = displayedFolds
                editor.unfoldSource = { [weak self] in
                    self?.model.unfoldAllSyntax()
                    self?.refreshFolding()
                }
            }
            layout.invalidateGlyphs(forCharacterRange: NSRange(location: 0, length: textView.string.utf16.count),
                                    changeInLength: 0, actualCharacterRange: nil)
            layout.invalidateLayout(forCharacterRange: NSRange(location: 0, length: textView.string.utf16.count),
                                    actualCharacterRange: nil)
            textView.needsDisplay = true
        }

        func modelDidChange() {
            highlighting.applyProviderHighlighting()
            refreshFolding()
            fulfillSourceReplacementRequest()
            refreshParserVisualization()
            if let request = model.revealRequest, request.id != handledRevealID {
                // Selecting text fires the AppKit delegate. Publish the new
                // selection after SwiftUI finishes updating the representable.
                Task { @MainActor [weak self] in self?.fulfillRevealRequest() }
            }
            if let request = model.editorScrollRequest, request.id != handledScrollID {
                Task { @MainActor [weak self] in self?.fulfillEditorScrollRequest() }
            }
            projection.updateRenderedEditingMode()
            projection.updateInspection()
            Task { @MainActor [weak self] in self?.updateViewportLocation() }
            guard !model.isRenderedEditingActive else { return }
            guard textView != nil, highlighting.fullPassFormatID != model.format.id else { return }
            highlighting.highlightWholeDocument()
        }

        // MARK: NSTextViewDelegate

        func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange,
                      replacementString: String?) -> Bool {
            if replacementString != nil {
                clearParserVisualization()
            }
            return true
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            // The external-sync path refreshes the cursor after its view update.
            guard !isSynchronizing else { return }
            updateCursorLocation()
            textView?.needsDisplay = true
            projection.renderedSelectionDidChange()
        }

        private func updateCursorLocation() {
            guard let textView else { return }
            let length = textView.textStorage?.length ?? 0
            let location = min(textView.selectedRange().location, length)
            let position = model.lineAndColumn(at: location)
            model.updateCursor(line: position.line, column: position.column,
                               selection: textView.selectedRange())
            (textView.enclosingScrollView?.verticalRulerView as? LineNumberRulerView)?
                .updateCurrentLine(position.line)
        }

        // MARK: NSTextStorageDelegate

        func textStorage(_ textStorage: NSTextStorage,
                         didProcessEditing editedMask: NSTextStorageEditActions,
                         range editedRange: NSRange, changeInLength delta: Int) {
            // Highlighting only changes attributes; ignoring those edits
            // prevents a feedback loop.
            guard editedMask.contains(.editedCharacters) else { return }
            isProcessingCharacterEdit = true
            defer { isProcessingCharacterEdit = false }

            let oldRange = NSRange(location: editedRange.location,
                                   length: editedRange.length - delta)
            var replacement = ""
            if !isSynchronizing {
                // Read only the replacement; do not materialize the whole file.
                replacement = (textStorage.mutableString as NSString)
                    .substring(with: editedRange)
                synchronizedGeneration = model.applyTextEdit(
                    editedRange: editedRange, delta: delta, replacement: replacement)
            }
            // Discard glyphs hidden by the previous revision after any edit.
            if !displayedFolds.isEmpty {
                Task { @MainActor [weak self] in self?.refreshFolding() }
            }
            // Direct storage edits bypass shouldChangeTextIn. Wait until
            // TextKit has processed the edit before touching layout attributes.
            if displayedVisualization != nil {
                Task { @MainActor [weak self] in self?.refreshParserVisualization() }
            }
            // A character change can invalidate the Markdown/HTML scanner state
            // for the edit point and everything after it. The highlighter keeps
            // the old states, shifted, to tell when the change stops mattering.
            highlighting.noteEdit(editedRange, delta: delta)

            if model.isRenderedEditingActive {
                if !isSynchronizing {
                    projection.observeRenderedEdit(oldRange: oldRange, replacement: replacement,
                                        textStorage: textStorage)
                } else {
                    projection.pendingRenderedFullPass = true
                }
                projection.scheduleRenderedProjection(full: projection.pendingRenderedFullPass,
                                           delay: .milliseconds(25))
            } else {
                if model.inspectsProjection && !isSynchronizing {
                    projection.observeRenderedEdit(oldRange: oldRange, replacement: replacement, textStorage: textStorage)
                }
                highlighting.schedule(editedRange, delta: delta)
            }
        }

        // MARK: Highlighting

        /// Synchronous source-highlighting pass used when rendered editing is
        /// turned off and by tests. Production normally uses the chunked pass.
        func applySourceHighlightingNow() {
            guard let storage = textView?.textStorage,
                  let highlighter = highlighting.currentHighlighter() else { return }
            highlighter.invalidateCheckpoints()
            highlighter.apply(to: storage,
                              in: NSRange(location: 0, length: storage.length))
            highlighter.propagate(in: storage)
            textView?.typingAttributes = theme.baseAttributes
        }

        /// The current projection, exposed for tests that need to assert the
        /// host and the presentation agree.
        var presentationForTesting: RenderedEditorPresentation? {
            projection.renderedPresentation
        }

        /// Image attachments currently installed in the text view, for tests.
        var renderedImageAttachmentsForTesting: [EditorNSTextView.RenderedImageAttachment] {
            (textView as? EditorNSTextView)?.renderedImages ?? []
        }

        /// Source lines whose height was reserved for an image, for tests.
        var renderedImageLinesForTesting: [Range<Int>] {
            projection.lastRenderedImageLines
        }


        func applyRenderedProjection(full: Bool) {
            projection.applyRenderedProjection(full: full)
        }

        func layoutManager(
            _ layoutManager: NSLayoutManager,
            shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
            properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
            characterIndexes charIndexes: UnsafePointer<Int>,
            font aFont: NSFont,
            forGlyphRange glyphRange: NSRange
        ) -> Int {
            if !model.foldedSourceRanges.isEmpty {
                var properties = Array(UnsafeBufferPointer(start: props, count: glyphRange.length))
                var changed = false
                for index in 0..<glyphRange.length where model.foldedSourceRanges.contains(where: {
                    NSLocationInRange(charIndexes[index], $0)
                }) {
                    properties[index] = .null
                    changed = true
                }
                if changed {
                    properties.withUnsafeBufferPointer {
                        layoutManager.setGlyphs(glyphs, properties: $0.baseAddress!,
                                                characterIndexes: charIndexes, font: aFont, forGlyphRange: glyphRange)
                    }
                    return glyphRange.length
                }
            }
            return projection.layoutManager(layoutManager, shouldGenerateGlyphs: glyphs, properties: props,
                                     characterIndexes: charIndexes, font: aFont, forGlyphRange: glyphRange)
        }

        func layoutManager(_ layoutManager: NSLayoutManager,
                           shouldUse action: NSLayoutManager.ControlCharacterAction,
                           forControlCharacterAt charIndex: Int) -> NSLayoutManager.ControlCharacterAction {
            if model.foldedSourceRanges.contains(where: { NSLocationInRange(charIndex, $0) }) {
                return .zeroAdvancement
            }
            return action
        }

        // MARK: Parser visualization

        /// Parser annotations are temporary layout attributes. They never enter
        /// text storage, so syntax highlighting, undo and file output remain
        /// unchanged.
        // Mid-line insertions need a little vertical space at the insertion
        // column so the hint never obscures the following real glyph.
        func layoutManager(_ layoutManager: NSLayoutManager,
                           shouldSetLineFragmentRect rect: UnsafeMutablePointer<NSRect>,
                           lineFragmentUsedRect used: UnsafeMutablePointer<NSRect>,
                           baselineOffset: UnsafeMutablePointer<CGFloat>,
                           in container: NSTextContainer, forGlyphRange glyphs: NSRange) -> Bool {
            let chars = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            if chars.length > 0, model.foldedSourceRanges.contains(where: {
                $0.location <= chars.location && NSMaxRange($0) >= NSMaxRange(chars)
            }) {
                rect.pointee.size.height = 0
                used.pointee.size.height = 0
                baselineOffset.pointee = 0
                return true
            }
            guard let editor = textView as? EditorNSTextView, !editor.recoveryInsertions.isEmpty else { return false }
            guard editor.recoveryInsertions.contains(where: {
                NSLocationInRange($0.offset, chars) && editor.needsGhostLane(at: $0.offset)
            }) else { return false }
            let height = editor.ghostLaneHeight
            rect.pointee.size.height += height
            used.pointee.size.height += height
            baselineOffset.pointee += height
            return true
        }

        func refreshParserVisualization() {
            guard !isProcessingCharacterEdit else { return }
            let visualization = model.pl0Visualization
            guard visualization != displayedVisualization else { return }
            clearParserVisualization()
            guard let visualization,
                  visualization.version == model.textRevision,
                  visualization.version == model.documentTextGeneration,
                  let textView,
                  let layoutManager = textView.layoutManager else { return }
            let length = textView.textStorage?.length ?? 0
            for annotation in visualization.annotations {
                guard let range = displayRange(for: annotation.range, length: length) else {
                    continue
                }
                var attributes = attributes(for: annotation)
                attributes[Self.parserMarker] = true
                layoutManager.addTemporaryAttributes(attributes, forCharacterRange: range)
            }
            displayedVisualization = visualization
            (textView as? EditorNSTextView)?.recoveryInsertions = visualization.insertions
            textView.needsDisplay = true
        }

        func fulfillRevealRequest() {
            guard let request = model.revealRequest,
                  request.id != handledRevealID,
                  let textView else { return }
            handledRevealID = request.id
            let length = textView.textStorage?.length ?? 0
            let location = min(max(request.range.location, 0), length)
            let end = min(max(request.range.end, location), length)
            let selection = NSRange(location: location, length: end - location)
            textView.window?.makeFirstResponder(textView)
            textView.setSelectedRange(selection)
            textView.scrollRangeToVisible(selection)
            updateCursorLocation()
            model.acknowledgeRevealRequest(id: request.id)
        }

        /// Scrolls the source editor to the line the user is reading in the
        /// preview. The caret is deliberately left alone: browsing the preview
        /// must not move the insertion point or steal first responder.
        func fulfillEditorScrollRequest() {
            guard let request = model.editorScrollRequest,
                  request.id != handledScrollID,
                  let textView else { return }
            handledScrollID = request.id
            defer { model.acknowledgeEditorScrollRequest(id: request.id) }

            let length = textView.textStorage?.length ?? 0
            let location = min(max(model.lineStart(atLine: request.line), 0), length)
            guard let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer,
                  let scrollView = textView.enclosingScrollView else {
                textView.scrollRangeToVisible(NSRange(location: location, length: 0))
                return
            }

            let lineRange = (textView.string as NSString).lineRange(
                for: NSRange(location: location, length: 0))
            layoutManager.ensureLayout(for: textContainer)
            var rect: NSRect
            if lineRange.length > 0 {
                let glyphRange = layoutManager.glyphRange(
                    forCharacterRange: lineRange, actualCharacterRange: nil)
                rect = layoutManager.boundingRect(forGlyphRange: glyphRange,
                                                  in: textContainer)
            } else {
                rect = layoutManager.extraLineFragmentRect
            }
            rect.origin.y += textView.textContainerInset.height

            let clipView = scrollView.contentView
            // Leave a little context above the target line instead of pinning
            // it to the very top edge.
            let y = rect.minY - clipView.bounds.height * 0.12
            let maximum = max(0, textView.frame.height - clipView.bounds.height)
            clipView.scroll(to: NSPoint(
                x: clipView.bounds.origin.x,
                y: min(max(0, y), maximum)))
            scrollView.reflectScrolledClipView(clipView)
        }

        func fulfillSourceReplacementRequest() {
            guard let request = model.sourceReplacementRequest,
                  request.id != handledReplacementID,
                  let textView else { return }
            handledReplacementID = request.id
            guard request.revision == model.documentTextGeneration else {
                model.acknowledgeSourceReplacement(id: request.id)
                return
            }
            let length = textView.textStorage?.length ?? 0
            let range = request.range.map { NSRange(location: $0.location, length: $0.length) }
                ?? NSRange(location: 0, length: length)
            guard NSMaxRange(range) <= length else {
                model.acknowledgeSourceReplacement(id: request.id)
                return
            }
            textView.window?.makeFirstResponder(textView)
            textView.insertText(request.text, replacementRange: range)
            model.acknowledgeSourceReplacement(id: request.id)
        }

        private func clearParserVisualization() {
            (textView as? EditorNSTextView)?.recoveryInsertions = []
            guard displayedVisualization != nil else { return }
            guard let textView, let layoutManager = textView.layoutManager else {
                displayedVisualization = nil
                return
            }
            let length = textView.textStorage?.length ?? 0
            var cursor = 0
            while cursor < length {
                var effectiveRange = NSRange(location: cursor, length: 1)
                let marker = layoutManager.temporaryAttribute(
                    Self.parserMarker, atCharacterIndex: cursor,
                    effectiveRange: &effectiveRange)
                let next = max(cursor + 1, NSMaxRange(effectiveRange))
                if marker != nil {
                    for key in Self.parserAttributeKeys {
                        let validRange = NSIntersectionRange(
                            effectiveRange, NSRange(location: 0, length: length))
                        layoutManager.removeTemporaryAttribute(key, forCharacterRange: validRange)
                    }
                }
                cursor = next
            }
            displayedVisualization = nil
            textView.needsDisplay = true
        }

        private func displayRange(for range: SourceRange, length: Int) -> NSRange? {
            guard length > 0 else { return nil }
            let location = min(max(range.location, 0), length)
            let end = min(max(range.end, location), length)
            if end > location {
                return NSRange(location: location, length: end - location)
            }
            // Missing tokens have zero-width source ranges. Anchor their visual
            // marker to the following character, or the preceding one at EOF.
            let anchor = location < length ? location : length - 1
            return NSRange(location: anchor, length: 1)
        }

        private func attributes(for annotation: PL0EditorVisualization.Annotation)
            -> [NSAttributedString.Key: Any] {
            let tooltip = annotation.message
            switch annotation.kind {
            case .error:
                return [.underlineStyle: Self.problemUnderline,
                        .underlineColor: NSColor.systemRed,
                        .toolTip: tooltip]
            case .warning:
                return [.underlineStyle: Self.problemUnderline,
                        .underlineColor: NSColor.systemOrange,
                        .toolTip: tooltip]
            case .information:
                return [.underlineStyle: NSUnderlineStyle.single.rawValue,
                        .underlineColor: NSColor.systemBlue,
                        .toolTip: tooltip]
            case .missingToken:
                return [.underlineStyle: NSUnderlineStyle.thick.rawValue,
                        .underlineColor: NSColor.systemOrange,
                        .backgroundColor: NSColor.systemOrange.withAlphaComponent(0.18),
                        .toolTip: tooltip]
            case .skippedToken:
                return [.strikethroughStyle: NSUnderlineStyle.single.rawValue,
                        .strikethroughColor: NSColor.systemRed,
                        .backgroundColor: NSColor.systemRed.withAlphaComponent(0.14),
                        .toolTip: tooltip]
            }
        }

        private static let problemUnderline = NSUnderlineStyle.thick
            .union(.patternDot).rawValue
        private static let parserMarker = NSAttributedString.Key(
            "io.github.hakkabon.ModEdit.parser-annotation")
        private static let parserAttributeKeys: [NSAttributedString.Key] = [
            .underlineStyle, .underlineColor, .strikethroughStyle,
            .strikethroughColor, .backgroundColor, .toolTip, parserMarker,
        ]

    }
}
