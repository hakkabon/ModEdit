import ModEditCore
import IncrementalParsing
import SwiftUI
import UIKit

/// Commands enter through UITextView so fixes, typing, undo and redo all use
/// one native edit path. The expected source prevents stale repairs from racing
/// a newer edit; active input-method composition is never replaced.
@MainActor
final class PadTextActions: ObservableObject {
    weak var view: UITextView?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var isComposing = false
    func update() {
        canUndo = view?.undoManager?.canUndo == true
        canRedo = view?.undoManager?.canRedo == true
        isComposing = view?.markedTextRange != nil
    }
    func undo() {
        guard let view, view.markedTextRange == nil else { return }
        view.undoManager?.undo()
        view.delegate?.textViewDidChange?(view)
        update()
    }
    func redo() {
        guard let view, view.markedTextRange == nil else { return }
        view.undoManager?.redo()
        view.delegate?.textViewDidChange?(view)
        update()
    }
    func replace(_ range: NSRange, with text: String, expectedSource: String,
                 actionName: String = "Apply repair", caret: Int? = nil) {
        guard let view, view.markedTextRange == nil, view.text.utf8.elementsEqual(expectedSource.utf8),
              range.location >= 0, range.length >= 0, NSMaxRange(range) <= view.textStorage.length,
              let start = view.position(from: view.beginningOfDocument, offset: range.location),
              let end = view.position(from: start, offset: range.length),
              let selected = view.textRange(from: start, to: end) else { return }
        view.becomeFirstResponder()
        view.undoManager?.beginUndoGrouping()
        view.replace(selected, withText: text)
        view.undoManager?.endUndoGrouping()
        view.undoManager?.setActionName(actionName)
        view.selectedRange = NSRange(location: caret ?? (range.location + text.utf16.count), length: 0)
        view.delegate?.textViewDidChange?(view)
        update()
    }
}

struct PadTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var selection: NSRange
    @Binding var stickyRoutine: PadPascalRoutine?
    let routines: [PadPascalRoutine]
    let supportsFolding: Bool
    let foldedRanges: [NSRange]
    let tokens: [LanguageProviderToken]
    let actions: PadTextActions

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        // TextKit 1 lets folding change layout while preserving native source
        // coordinates, input, and undo history in the text view.
        let view = supportsFolding ? UITextView(usingTextLayoutManager: false) : UITextView()
        if supportsFolding { view.layoutManager.delegate = context.coordinator }
        view.font = .monospacedSystemFont(ofSize: 15, weight: .regular)
        view.backgroundColor = .systemBackground
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.alwaysBounceVertical = true
        view.textContainerInset = UIEdgeInsets(top: 12, left: 8, bottom: 12, right: 8)
        view.delegate = context.coordinator
        view.accessibilityIdentifier = "SourceEditor"
        actions.view = view
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.updating = true
        defer {
            context.coordinator.updating = false
            context.coordinator.updateStickyRoutine(in: view)
        }
        // Check composition before touching characters or selection, not only
        // before styling. SwiftUI may deliver older model values mid-composition.
        guard view.markedTextRange == nil else { return }
        let textChanged = !view.text.utf8.elementsEqual(text.utf8)
        if textChanged { view.text = text; view.undoManager?.removeAllActions() }
        context.coordinator.updateFolds(foldedRanges, in: view)
        let range = NSRange(location: min(selection.location, view.textStorage.length),
                            length: min(selection.length, max(0, view.textStorage.length - selection.location)))
        if view.selectedRange != range {
            view.selectedRange = range
            view.scrollRangeToVisible(range)
        }
        guard view.markedTextRange == nil else { return }
        guard textChanged || context.coordinator.tokens != tokens else { return }
        context.coordinator.tokens = tokens
        let undo = view.undoManager
        undo?.disableUndoRegistration()
        defer { undo?.enableUndoRegistration() }
        let storage = view.textStorage
        storage.beginEditing()
        storage.setAttributes([.font: UIFont.monospacedSystemFont(ofSize: 15, weight: .regular),
                               .foregroundColor: UIColor.label],
                              range: NSRange(location: 0, length: storage.length))
        for token in tokens {
            let range = NSRange(location: token.range.location, length: token.range.length)
            guard NSMaxRange(range) <= storage.length else { continue }
            let color: UIColor
            switch token.classification {
            case "keyword": color = .systemPurple
            case "string": color = .systemRed
            case "comment": color = .systemGreen
            case "number", "heading": color = .systemBlue
            case "strong", "emphasis", "link": color = .systemIndigo
            case "code": color = .systemOrange
            default: color = .label
            }
            storage.addAttribute(.foregroundColor, value: color, range: range)
        }
        storage.endEditing()
        view.typingAttributes = [.font: UIFont.monospacedSystemFont(ofSize: 15, weight: .regular),
                                 .foregroundColor: UIColor.label]
    }

    // UIKit invokes this text view’s layout delegate on the main actor.
    final class Coordinator: NSObject, UITextViewDelegate, @preconcurrency NSLayoutManagerDelegate {
        var parent: PadTextView
        var updating = false
        var tokens: [LanguageProviderToken] = []
        private var displayedFolds: [NSRange] = []
        private var pendingRoutine: PadPascalRoutine?
        private var routineUpdateScheduled = false
        init(_ parent: PadTextView) { self.parent = parent }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard !updating, let view = scrollView as? UITextView else { return }
            updateStickyRoutine(in: view)
        }

        func updateStickyRoutine(in view: UITextView) {
            pendingRoutine = nil
            if !parent.routines.isEmpty, view.markedTextRange == nil, view.bounds.height > 0 {
                let layout = view.layoutManager
                let container = view.textContainer
                let y = view.bounds.minY - view.textContainerInset.top
                if y > 0, layout.numberOfGlyphs > 0 {
                    let point = CGPoint(x: container.lineFragmentPadding, y: y)
                    let glyph = layout.glyphIndex(for: point, in: container)
                    if glyph < layout.numberOfGlyphs {
                        let offset = layout.characterIndexForGlyph(at: glyph)
                        // Pick the innermost enclosing routine whose heading has scrolled away.
                        pendingRoutine = parent.routines.filter {
                            $0.headerEnd <= offset && offset < $0.range.upperBound
                        }.min { $0.range.length < $1.range.length }
                    }
                }
            }
            guard !routineUpdateScheduled, parent.stickyRoutine != pendingRoutine else { return }
            routineUpdateScheduled = true
            // SwiftUI updates can also create layout and scroll callbacks.
            // Publish only the latest heading, outside updateUIView.
            Task { @MainActor [weak self] in
                guard let self else { return }
                routineUpdateScheduled = false
                if parent.stickyRoutine != pendingRoutine { parent.stickyRoutine = pendingRoutine }
            }
        }

        func updateFolds(_ folds: [NSRange], in view: UITextView) {
            guard folds != displayedFolds else { return }
            displayedFolds = folds
            let range = NSRange(location: 0, length: view.textStorage.length)
            view.layoutManager.invalidateGlyphs(forCharacterRange: range, changeInLength: 0, actualCharacterRange: nil)
            view.layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        }

        func layoutManager(_ layoutManager: NSLayoutManager,
                           shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                           properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
                           characterIndexes: UnsafePointer<Int>, font: UIFont,
                           forGlyphRange range: NSRange) -> Int {
            guard !displayedFolds.isEmpty else { return 0 }
            var properties = Array(UnsafeBufferPointer(start: props, count: range.length))
            var changed = false
            for index in properties.indices where displayedFolds.contains(where: {
                NSLocationInRange(characterIndexes[index], $0)
            }) {
                properties[index] = .null
                changed = true
            }
            guard changed else { return 0 }
            properties.withUnsafeBufferPointer {
                layoutManager.setGlyphs(glyphs, properties: $0.baseAddress!, characterIndexes: characterIndexes,
                                        font: font, forGlyphRange: range)
            }
            return range.length
        }

        func layoutManager(_ layoutManager: NSLayoutManager,
                           shouldUse action: NSLayoutManager.ControlCharacterAction,
                           forControlCharacterAt index: Int) -> NSLayoutManager.ControlCharacterAction {
            displayedFolds.contains { NSLocationInRange(index, $0) } ? .zeroAdvancement : action
        }

        func layoutManager(_ layoutManager: NSLayoutManager,
                           shouldSetLineFragmentRect rect: UnsafeMutablePointer<CGRect>,
                           lineFragmentUsedRect used: UnsafeMutablePointer<CGRect>,
                           baselineOffset: UnsafeMutablePointer<CGFloat>,
                           in container: NSTextContainer, forGlyphRange glyphs: NSRange) -> Bool {
            guard !displayedFolds.isEmpty else { return false }
            let chars = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            guard chars.length > 0, displayedFolds.contains(where: {
                $0.location <= chars.location && NSMaxRange($0) >= NSMaxRange(chars)
            }) else { return false }
            rect.pointee.size.height = 0
            used.pointee.size.height = 0
            baselineOffset.pointee = 0
            return true
        }

        func textViewDidChange(_ view: UITextView) {
            guard !updating else { return }
            if !parent.text.utf8.elementsEqual(view.text.utf8) {
                updateFolds([], in: view)
                parent.text = view.text
            }
            parent.selection = view.selectedRange
            Task { @MainActor [weak self] in self?.parent.actions.update() }
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            guard !updating else { return }
            parent.selection = view.selectedRange
            Task { @MainActor [weak self] in self?.parent.actions.update() }
        }
    }
}
