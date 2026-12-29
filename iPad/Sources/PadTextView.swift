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
    let tokens: [LanguageProviderToken]
    let actions: PadTextActions

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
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
        defer { context.coordinator.updating = false }
        // Check composition before touching characters or selection, not only
        // before styling. SwiftUI may deliver older model values mid-composition.
        guard view.markedTextRange == nil else { return }
        let textChanged = !view.text.utf8.elementsEqual(text.utf8)
        if textChanged { view.text = text; view.undoManager?.removeAllActions() }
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

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: PadTextView
        var updating = false
        var tokens: [LanguageProviderToken] = []
        init(_ parent: PadTextView) { self.parent = parent }

        func textViewDidChange(_ view: UITextView) {
            guard !updating else { return }
            if !parent.text.utf8.elementsEqual(view.text.utf8) { parent.text = view.text }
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
