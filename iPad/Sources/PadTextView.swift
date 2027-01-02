import ModEditCore
import IncrementalParsing
import SwiftUI
import UIKit

enum PadProblemDirection {
    case previous, next
}

enum PadCompletionMovement {
    case previous, next, previousPage, nextPage, first, last

    func destination(from index: Int, lastIndex: Int, pageSize: Int) -> Int {
        switch self {
        case .previous: max(index - 1, 0)
        case .next: min(index + 1, lastIndex)
        case .previousPage: max(index - pageSize, 0)
        case .nextPage: min(index + pageSize, lastIndex)
        case .first: 0
        case .last: lastIndex
        }
    }
}

struct PadMemberCompletionCommands {
    let move: ((PadCompletionMovement) -> Void)?
    let accept: (() -> Void)?
    let dismiss: () -> Void
    let acceptAndContinue: () -> Bool
}

extension LanguageProviderRecoveryAction {
    var padMissingSpelling: String? {
        switch self {
        case .insert(let spelling, _):
            return spelling
        case .replace(_, let range, let spelling) where range.isEmpty:
            return spelling
        default:
            return nil
        }
    }
}

struct PadRecoveryHint: Equatable {
    let edit: LanguageProviderRecoveryEdit
    let label: String
    var offset: Int { edit.range.location }

    static func make(from edits: [LanguageProviderRecoveryEdit], sourceLength: Int) -> [Self] {
        var shownOffsets: Set<Int> = []
        return edits.compactMap { edit in
            let offset = edit.range.location
            guard offset >= 0, offset <= sourceLength,
                  let spelling = edit.action.padMissingSpelling else { return nil }
            let text = spelling.trimmingCharacters(in: .whitespacesAndNewlines)
            // A hint applies exactly one provider edit. If several insertions
            // share an anchor, apply the first and let analysis refresh the rest.
            guard !text.isEmpty, shownOffsets.insert(offset).inserted else { return nil }
            return Self(edit: edit, label: "insert " + text)
        }.sorted { $0.offset < $1.offset }
    }
}

@MainActor
private final class PadPascalTextView: UITextView {
    private var hints: [PadRecoveryHint] = []
    private var hintButtons: [UIButton] = []
    var applyRecoveryHint: ((LanguageProviderRecoveryEdit) -> Void)?
    var revealDiagnostic: ((LanguageProviderDiagnostic) -> Void)?
    var onNavigateProblem: ((PadProblemDirection) -> Void)?
    var selectedQuickFix: (() -> LanguageProviderRecoveryEdit?)?
    var canComplete: (() -> Bool)?
    var onComplete: (() -> Void)?
    var memberCompletionCommands: (() -> PadMemberCompletionCommands?)?
    private var diagnostics: [LanguageProviderDiagnostic] = []
    private var activeDiagnosticID: String?
    private var underlines: [String: [UIButton]] = [:]
    private var folded: [NSRange] = []
    private let hintFont = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    var ghostLaneHeight: CGFloat { ceil(hintFont.lineHeight) + 2 }

    override var keyCommands: [UIKeyCommand]? {
        let inherited = super.keyCommands ?? []
        var commands = [
            editorKey(UIKeyCommand.inputUpArrow, title: "Previous Problem", action: #selector(previousProblem)),
            editorKey(UIKeyCommand.inputDownArrow, title: "Next Problem", action: #selector(nextProblem)),
            editorKey(UIKeyCommand.inputRightArrow, title: "Apply Quick Fix", action: #selector(applySelectedQuickFix)),
            editorKey("k", title: "Complete", action: #selector(completePascal)),
        ]
        if let member = activeMemberCommands {
            commands.append(editorKey(UIKeyCommand.inputEscape, title: "Dismiss Completions",
                                      modifiers: [], action: #selector(dismissMembers)))
            if member.accept != nil {
                commands += [
                    editorKey(UIKeyCommand.inputUpArrow, title: "Previous Completion",
                              modifiers: [], action: #selector(previousMember)),
                    editorKey(UIKeyCommand.inputDownArrow, title: "Next Completion",
                              modifiers: [], action: #selector(nextMember)),
                    editorKey(UIKeyCommand.inputPageUp, title: "Previous Completion Page",
                              modifiers: [], action: #selector(previousMemberPage)),
                    editorKey(UIKeyCommand.inputPageDown, title: "Next Completion Page",
                              modifiers: [], action: #selector(nextMemberPage)),
                    editorKey(UIKeyCommand.inputHome, title: "First Completion",
                              modifiers: [], action: #selector(firstMember)),
                    editorKey(UIKeyCommand.inputEnd, title: "Last Completion",
                              modifiers: [], action: #selector(lastMember)),
                    editorKey("\t", title: "Accept Completion", modifiers: [], action: #selector(acceptMember)),
                    editorKey("\r", title: "Accept Completion", modifiers: [], action: #selector(acceptMember))
                ]
            }
        }
        return commands + inherited
    }

    private var activeMemberCommands: PadMemberCompletionCommands? {
        guard markedTextRange == nil else { return nil }
        return memberCompletionCommands?()
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(previousProblem) || action == #selector(nextProblem) {
            return markedTextRange == nil && !diagnostics.isEmpty
        }
        if action == #selector(applySelectedQuickFix) {
            return markedTextRange == nil && selectedQuickFix?() != nil
        }
        if action == #selector(completePascal) {
            return activeMemberCommands?.accept != nil || (markedTextRange == nil && canComplete?() == true)
        }
        return super.canPerformAction(action, withSender: sender)
    }

    private func editorKey(_ input: String, title: String,
                           modifiers: UIKeyModifierFlags = [.command, .alternate],
                           action: Selector) -> UIKeyCommand {
        let command = UIKeyCommand(input: input, modifierFlags: modifiers, action: action)
        command.discoverabilityTitle = title
        // Treat these chords as editor commands even when UIKit would move the caret.
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    @objc private func previousProblem() { navigateProblem(.previous) }
    @objc private func nextProblem() { navigateProblem(.next) }

    @objc private func applySelectedQuickFix() {
        guard markedTextRange == nil, let edit = selectedQuickFix?() else { return }
        applyRecoveryHint?(edit)
    }

    @objc private func previousMember() { activeMemberCommands?.move?(.previous) }
    @objc private func nextMember() { activeMemberCommands?.move?(.next) }
    @objc private func previousMemberPage() { activeMemberCommands?.move?(.previousPage) }
    @objc private func nextMemberPage() { activeMemberCommands?.move?(.nextPage) }
    @objc private func firstMember() { activeMemberCommands?.move?(.first) }
    @objc private func lastMember() { activeMemberCommands?.move?(.last) }
    @objc private func acceptMember() { activeMemberCommands?.accept?() }
    @objc private func dismissMembers() { activeMemberCommands?.dismiss() }

    @objc private func completePascal() {
        if let accept = activeMemberCommands?.accept {
            accept()
            return
        }
        guard markedTextRange == nil, canComplete?() == true else { return }
        onComplete?()
    }

    private func navigateProblem(_ direction: PadProblemDirection) {
        guard markedTextRange == nil, !diagnostics.isEmpty else { return }
        onNavigateProblem?(direction)
    }

    func setRecoveryHints(_ hints: [PadRecoveryHint], folded: [NSRange]) {
        guard hints != self.hints || folded != self.folded else { return }
        self.hints = hints
        self.folded = folded
        hintButtons.forEach { $0.removeFromSuperview() }
        hintButtons = hints.map { hint in
            let button = UIButton(type: .system)
            button.titleLabel?.font = hintFont
            button.titleLabel?.lineBreakMode = .byTruncatingTail
            button.contentHorizontalAlignment = .leading
            button.setTitle(hint.label, for: .normal)
            button.setTitleColor(.secondaryLabel, for: .normal)
            button.accessibilityIdentifier = "PascalRecoveryHint-\(hint.offset)"
            button.accessibilityHint = "Applies the suggested Pascal repair"
            button.isHidden = true
            button.addAction(UIAction { [weak self] _ in
                guard let self, markedTextRange == nil, self.hints.contains(hint) else { return }
                applyRecoveryHint?(hint.edit)
            }, for: .touchUpInside)
            addSubview(button)
            return button
        }
        let full = NSRange(location: 0, length: textStorage.length)
        layoutManager.invalidateLayout(forCharacterRange: full, actualCharacterRange: nil)
        setNeedsLayout()
    }

    func setDiagnostics(_ diagnostics: [LanguageProviderDiagnostic], activeID: String?) {
        guard diagnostics != self.diagnostics || activeID != activeDiagnosticID else { return }
        if diagnostics != self.diagnostics {
            underlines.values.flatMap { $0 }.forEach { $0.removeFromSuperview() }
            underlines.removeAll()
            self.diagnostics = diagnostics
        }
        activeDiagnosticID = activeID
        setNeedsLayout()
    }

    private func underlineRects(for range: SourceRange) -> [CGRect] {
        guard markedTextRange == nil, range.upperBound <= textStorage.length,
              !folded.contains(where: {
                  NSLocationInRange(range.location, $0) ||
                    NSIntersectionRange($0, NSRange(location: range.location, length: range.length)).length > 0
              }),
              let start = position(from: beginningOfDocument, offset: range.location) else { return [] }
        if range.isEmpty {
            let caret = caretRect(for: start)
            return [CGRect(x: max(textContainerInset.left, caret.minX - 8),
                           y: caret.minY, width: 8, height: caret.height)]
        }
        guard let end = position(from: start, offset: range.length),
              let span = textRange(from: start, to: end) else { return [] }
        return selectionRects(for: span).map(\.rect)
    }

    private func layoutDiagnosticUnderlines() {
        let lineHeight = font?.lineHeight ?? 18
        for diagnostic in diagnostics {
            let rects = underlineRects(for: diagnostic.range).filter { $0.width > 0 && $0.intersects(bounds) }
            var buttons = underlines[diagnostic.id, default: []]
            while buttons.count < rects.count {
                let button = UIButton(type: .custom)
                button.accessibilityIdentifier = "PascalDiagnostic-\(diagnostic.id)"
                button.accessibilityLabel = diagnostic.message
                button.accessibilityHint = "Shows this diagnostic in Problems"
                button.addAction(UIAction { [weak self] _ in
                    guard let self, markedTextRange == nil, diagnostics.contains(diagnostic) else { return }
                    revealDiagnostic?(diagnostic)
                }, for: .touchUpInside)
                // A small hit area sits at the baseline so taps on the text
                // itself still use UITextView’s normal caret placement.
                let stroke = CALayer()
                stroke.name = "Diagnostic underline"
                button.layer.addSublayer(stroke)
                addSubview(button)
                buttons.append(button)
            }
            underlines[diagnostic.id] = buttons
            for (index, button) in buttons.enumerated() {
                button.isHidden = index >= rects.count
                guard index < rects.count else { continue }
                let rect = rects[index]
                let bottom = min(rect.maxY, rect.minY + lineHeight)
                button.frame = CGRect(x: rect.minX, y: bottom - 6, width: rect.width, height: 9)
                let color: UIColor = switch diagnostic.severity {
                case .error: .systemRed
                case .warning: .systemOrange
                default: .systemBlue
                }
                let weight: CGFloat = activeDiagnosticID == diagnostic.id ? 3 : 2
                if let stroke = button.layer.sublayers?.first(where: { $0.name == "Diagnostic underline" }) {
                    stroke.frame = CGRect(x: 0, y: 6 - weight, width: rect.width, height: weight)
                    stroke.backgroundColor = color.resolvedColor(with: traitCollection).cgColor
                }
            }
        }
    }

    func needsGhostLane(in range: NSRange) -> Bool {
        hints.contains { NSLocationInRange($0.offset, range) && needsGhostLane(at: $0.offset) }
    }

    private func needsGhostLane(at offset: Int) -> Bool {
        guard offset < textStorage.length else { return false }
        let scalar = textStorage.mutableString.character(at: offset)
        return scalar != 10 && scalar != 13
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutDiagnosticUnderlines()
        // Buttons are scroll-content adornments. Text storage and the native
        // selection stay in original source coordinates.
        for (hint, button) in zip(hints, hintButtons) {
            guard markedTextRange == nil, hint.offset <= textStorage.length,
                  !folded.contains(where: { NSLocationInRange(hint.offset, $0) }),
                  let position = position(from: beginningOfDocument, offset: hint.offset) else {
                button.isHidden = true
                continue
            }
            let caret = caretRect(for: position)
            let size = (hint.label as NSString).size(withAttributes: [.font: hintFont])
            let inLane = needsGhostLane(at: hint.offset)
            var y = caret.midY - size.height / 2
            if inLane {
                let glyph = layoutManager.glyphIndexForCharacter(at: hint.offset)
                if glyph < layoutManager.numberOfGlyphs {
                    y = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).maxY
                        + textContainerInset.top - ghostLaneHeight
                }
            }
            let rightEdge = bounds.width - textContainerInset.right
            let width = min(size.width, max(0, rightEdge - textContainerInset.left))
            let desiredX = caret.minX + (inLane ? 0 : 3)
            let x = inLane ? min(desiredX, rightEdge - width) : desiredX
            button.frame = CGRect(x: x, y: y, width: min(width, max(0, rightEdge - x)), height: size.height)
            button.isHidden = button.frame.width <= 0 || !button.frame.intersects(bounds)
        }
    }
}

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
    @discardableResult
    func replace(_ range: NSRange, with text: String, expectedSource: String,
                 actionName: String = "Apply repair", caret: Int? = nil) -> Bool {
        guard let view, view.markedTextRange == nil, view.text.utf8.elementsEqual(expectedSource.utf8),
              range.location >= 0, range.length >= 0, NSMaxRange(range) <= view.textStorage.length,
              let start = view.position(from: view.beginningOfDocument, offset: range.location),
              let end = view.position(from: start, offset: range.length),
              let selected = view.textRange(from: start, to: end) else { return false }
        view.becomeFirstResponder()
        view.undoManager?.beginUndoGrouping()
        view.replace(selected, withText: text)
        view.undoManager?.endUndoGrouping()
        view.undoManager?.setActionName(actionName)
        view.selectedRange = NSRange(location: caret ?? (range.location + text.utf16.count), length: 0)
        view.delegate?.textViewDidChange?(view)
        update()
        return true
    }
    func applyPascalRepair(_ range: NSRange, with text: String, expectedSource: String) {
        guard let view, view.markedTextRange == nil,
              view.text.utf8.elementsEqual(expectedSource.utf8),
              range.location >= 0, range.length >= 0, NSMaxRange(range) <= view.textStorage.length else { return }
        replacePascalSource(in: range, with: text, selection: NSRange(location: range.location + text.utf16.count, length: 0))
    }

    private func replacePascalSource(in range: NSRange, with text: String, selection: NSRange) {
        guard let view, NSMaxRange(range) <= view.textStorage.length else { return }
        let previous = view.textStorage.mutableString.substring(with: range)
        let previousSelection = view.selectedRange
        let replacementRange = NSRange(location: range.location, length: text.utf16.count)
        view.undoManager?.registerUndo(withTarget: self) { target in
            // UITextView's undo manager invokes edit history on the UI thread.
            MainActor.assumeIsolated {
                target.replacePascalSource(in: replacementRange, with: previous, selection: previousSelection)
            }
        }
        view.undoManager?.setActionName("Apply repair")
        // UITextInput replacement can apply smart punctuation to unrelated
        // text. Parser repairs must change only the provider's source range.
        view.textStorage.replaceCharacters(in: range, with: text)
        view.selectedRange = selection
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
    let recoveryHints: [PadRecoveryHint]
    let applyRecoveryHint: (LanguageProviderRecoveryEdit) -> Void
    let diagnostics: [LanguageProviderDiagnostic]
    let activeDiagnosticID: String?
    let revealDiagnostic: (LanguageProviderDiagnostic) -> Void
    let navigateProblem: (PadProblemDirection) -> Void
    let selectedQuickFix: () -> LanguageProviderRecoveryEdit?
    let canComplete: () -> Bool
    let complete: () -> Void
    let didInsertPascalDot: (NSRange) -> Void
    let didRestorePascalEdit: (NSRange) -> Void
    let memberCompletionCommands: () -> PadMemberCompletionCommands?
    let tokens: [LanguageProviderToken]
    let actions: PadTextActions

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        // TextKit 1 lets folding change layout while preserving native source
        // coordinates, input, and undo history in the text view.
        let view: UITextView
        if supportsFolding {
            let storage = NSTextStorage()
            let layout = NSLayoutManager()
            let container = NSTextContainer()
            storage.addLayoutManager(layout)
            layout.addTextContainer(container)
            let pascalView = PadPascalTextView(frame: .zero, textContainer: container)
            layout.delegate = context.coordinator
            context.coordinator.pascalView = pascalView
            context.coordinator.observePascalHistory()
            pascalView.applyRecoveryHint = { [weak coordinator = context.coordinator] edit in
                coordinator?.parent.applyRecoveryHint(edit)
            }
            pascalView.revealDiagnostic = { [weak coordinator = context.coordinator] diagnostic in
                coordinator?.parent.revealDiagnostic(diagnostic)
            }
            pascalView.onNavigateProblem = { [weak coordinator = context.coordinator] direction in
                coordinator?.parent.navigateProblem(direction)
            }
            pascalView.selectedQuickFix = { [weak coordinator = context.coordinator] in
                coordinator?.parent.selectedQuickFix()
            }
            pascalView.canComplete = { [weak coordinator = context.coordinator] in
                coordinator?.parent.canComplete() == true
            }
            pascalView.onComplete = { [weak coordinator = context.coordinator] in
                coordinator?.parent.complete()
            }
            pascalView.memberCompletionCommands = { [weak coordinator = context.coordinator] in
                coordinator?.parent.memberCompletionCommands()
            }
            view = pascalView
        } else {
            view = UITextView()
        }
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
        guard view.markedTextRange == nil else {
            context.coordinator.pascalView?.setRecoveryHints([], folded: foldedRanges)
            context.coordinator.pascalView?.setDiagnostics([], activeID: nil)
            return
        }
        let textChanged = !view.text.utf8.elementsEqual(text.utf8)
        if textChanged { view.text = text; view.undoManager?.removeAllActions() }
        context.coordinator.updateFolds(foldedRanges, in: view)
        context.coordinator.pascalView?.setRecoveryHints(recoveryHints, folded: foldedRanges)
        context.coordinator.pascalView?.setDiagnostics(diagnostics, activeID: activeDiagnosticID)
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
        fileprivate weak var pascalView: PadPascalTextView?
        var updating = false
        var tokens: [LanguageProviderToken] = []
        private var pendingDotCaret: NSRange?
        private var displayedFolds: [NSRange] = []
        private var pendingRoutine: PadPascalRoutine?
        private var routineUpdateScheduled = false
        init(_ parent: PadTextView) { self.parent = parent }

        func observePascalHistory() {
            let center = NotificationCenter.default
            for name in [Notification.Name.NSUndoManagerDidUndoChange, Notification.Name.NSUndoManagerDidRedoChange] {
                center.addObserver(self, selector: #selector(pascalHistoryDidChange(_:)), name: name, object: nil)
            }
        }

        @objc private func pascalHistoryDidChange(_ notification: Notification) {
            guard let view = pascalView, let manager = notification.object as? UndoManager,
                  manager === view.undoManager else { return }
            let restoredText = view.text ?? ""
            // Read the caret after UIKit finishes applying the history entry.
            // Skip the notification if another edit has already replaced it.
            Task { @MainActor [weak self, weak view] in
                guard let self, let view, view.isFirstResponder, view.markedTextRange == nil,
                      view.text.utf8.elementsEqual(restoredText.utf8) else { return }
                textViewDidChange(view)
                parent.didRestorePascalEdit(view.selectedRange)
            }
        }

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
            let chars = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            guard chars.length > 0 else { return false }
            if displayedFolds.contains(where: {
                $0.location <= chars.location && NSMaxRange($0) >= NSMaxRange(chars)
            }) {
                rect.pointee.size.height = 0
                used.pointee.size.height = 0
                baselineOffset.pointee = 0
                return true
            }
            if let pascalView, pascalView.needsGhostLane(in: chars) {
                rect.pointee.size.height += pascalView.ghostLaneHeight
                used.pointee.size.height += pascalView.ghostLaneHeight
                return true
            }
            return false
        }

        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange,
                      replacementText replacement: String) -> Bool {
            // Only a single new dot queues completion. Applying an editor
            // command or refreshing TextKit does not go through this callback.
            pendingDotCaret = nil
            if pascalView === view, replacement == ".", range.length == 0,
               view.markedTextRange == nil, view.undoManager?.isUndoing != true,
               view.undoManager?.isRedoing != true {
                // A highlighted field and its trailing dot are one native edit.
                // With no current match, let UIKit insert the dot normally.
                if range == view.selectedRange,
                   parent.memberCompletionCommands()?.acceptAndContinue() == true { return false }
                pendingDotCaret = NSRange(location: range.location + 1, length: 0)
            }
            return true
        }

        func textViewDidChange(_ view: UITextView) {
            guard !updating else { return }
            let dotCaret = pendingDotCaret
            pendingDotCaret = nil
            if !parent.text.utf8.elementsEqual(view.text.utf8) {
                pascalView?.setRecoveryHints([], folded: [])
                pascalView?.setDiagnostics([], activeID: nil)
                updateFolds([], in: view)
                parent.text = view.text
                if dotCaret == view.selectedRange, view.markedTextRange == nil {
                    parent.didInsertPascalDot(view.selectedRange)
                }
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
