import AppKit
import Foundation
import IncrementalParsing
import Testing
@testable import ModEditCore
@testable import ModEditAppKit

@Suite(.serialized)
struct BibTeXWorkflowTests {
    @Test func bibliographyIsARegisteredSourceFormat() {
        let provider = FormatRegistry.standard.provider(withID: "bibtex")
        #expect(provider?.documentFormat.fileExtensions == ["bib"])
        #expect(provider?.documentFormat.supportsPreview == false)
        #expect(FormatRegistry.standard.format(for: .bibTeXSource).id == "bibtex")
        #expect(provider?.descriptor.distribution == .externalLanguageKit)
    }

    @Test @MainActor func citationRevealsBibliographyKeyAndTracksExternalEdits() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("main.tex")
        let bibliography = directory.appendingPathComponent("refs.bib")
        let bib = "@book{knuth, title={A {Nested} Title}}"
        try bib.write(to: bibliography, atomically: true, encoding: .utf8)
        let source = #"\bibliography{refs} \cite{knuth}"#
        let document = EditorDocument()
        document.setText(source)
        let model = EditorModel(document: document)
        model.setFormat(LaTeXFormat())
        model.documentURL = root
        let coordinator = EditorTextView.Coordinator(model: model)
        let view = NSTextView()
        view.string = source
        coordinator.attach(to: view)
        view.setSelectedRange(NSRange(location: (source as NSString).range(of: "knuth").location, length: 0))
        var revealed: LaTeXProjectNavigation.Target?
        model.revealProjectTarget = { revealed = $0; return true }
        await model.refreshLanguageDiagnostics()
        #expect(model.problemCount == 0)
        #expect(await model.goToDefinition())
        #expect(revealed?.url == bibliography)
        #expect(revealed?.range == 6..<11)
        try "@book{renamed,title={X}}".write(to: bibliography, atomically: true, encoding: .utf8)
        await model.refreshLanguageDiagnostics()
        #expect(model.languageAnalysis?.diagnostics.map(\.message) == ["Unresolved citation ‘knuth’"])
        #expect(await model.goToDefinition() == false)
    }

    @Test @MainActor func providerColorsWaitForTheMatchingSourceRevision() async throws {
        let document = EditorDocument()
        document.setText("@book{k, title={One}}")
        let model = EditorModel(document: document)
        model.setFormat(BibTeXFormat())
        let coordinator = EditorTextView.Coordinator(model: model)
        let view = NSTextView()
        view.string = model.textSnapshot()
        coordinator.attach(to: view)
        await model.refreshLanguageDiagnostics()
        coordinator.modelDidChange()
        view.textStorage?.replaceCharacters(in: NSRange(location: 0, length: 0), with: "\n")
        let field = (view.string as NSString).range(of: "title").location
        view.textStorage?.addAttribute(.foregroundColor, value: NSColor.green,
                                       range: NSRange(location: field, length: 5))
        coordinator.modelDidChange()
        #expect(view.textStorage?.attribute(.foregroundColor, at: field, effectiveRange: nil) as? NSColor == NSColor.green)
        await model.refreshLanguageDiagnostics()
        coordinator.modelDidChange()
        let color = view.textStorage?.attribute(.foregroundColor, at: field, effectiveRange: nil) as? NSColor
        let expected = model.preferences.theme.attributes(for: .attributeName)[.foregroundColor] as? NSColor
        #expect(color?.usingColorSpace(.deviceRGB) == expected?.usingColorSpace(.deviceRGB))
    }

    @Test @MainActor func bibliographyRepairsAreRevisionCheckedAndUndoable() async throws {
        let source = "@book{k, title={Nested"
        let document = EditorDocument()
        document.setText(source)
        let model = EditorModel(document: document)
        model.setFormat(BibTeXFormat())
        let coordinator = EditorTextView.Coordinator(model: model)
        let view = NSTextView()
        view.allowsUndo = true
        view.string = source
        coordinator.attach(to: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        window.makeFirstResponder(view)
        defer { window.contentView = nil }
        await model.refreshLanguageDiagnostics()
        coordinator.modelDidChange()
        let field = (source as NSString).range(of: "title").location
        let actual = view.textStorage?.attribute(.foregroundColor, at: field, effectiveRange: nil) as? NSColor
        let expected = model.preferences.theme.attributes(for: .attributeName)[.foregroundColor] as? NSColor
        #expect(actual?.usingColorSpace(.deviceRGB) == expected?.usingColorSpace(.deviceRGB))
        #expect(model.problemCount > 0)
        let replacement = try #require(model.suggestedReplacements.first)
        #expect(replacement.value == "}}")
        model.applySuggestedFix(replacement.key, revision: model.textRevision)
        coordinator.fulfillSourceReplacementRequest()
        #expect(model.textSnapshot() == source + "}}")
        let undo = try #require(view.undoManager)
        undo.undo()
        #expect(model.textSnapshot() == source)
    }
}
