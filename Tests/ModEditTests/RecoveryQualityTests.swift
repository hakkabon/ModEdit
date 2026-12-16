import AppKit
import Testing
import UniformTypeIdentifiers
import WebKit
@testable import ModEditCore
@testable import ModEditAppKit

/// Exercises the same revision-bound action as a Problems button, then lets
/// SwiftUI deliver the replacement to TextKit and its real undo manager.
extension LivePreviewWindowTests {
    @Test func markdownMetadataColorsTrackRevisionWithoutChangingSource() async throws {
        let source = "---\ncount: 123\n---\n\nBody 456\n"
        try await withRecoveryWindow(.markdownText, source) { model, editor, _ in
            let layout = try #require(editor.layoutManager)
            let offset = (source as NSString).range(of: "123").location
            try await waitForRecovery {
                (layout.temporaryAttribute(.foregroundColor, atCharacterIndex: offset, effectiveRange: nil) as? NSColor)?.usingColorSpace(.deviceRGB)
                    == model.preferences.theme.color(for: .number).usingColorSpace(.deviceRGB)
            }
            #expect(editor.string == source)
            editor.insertText("Body 456\n", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            try await waitForRecovery { model.languageAnalysis?.revision.rawValue == model.textRevision }
            #expect(layout.temporaryAttribute(.foregroundColor, atCharacterIndex: 0, effectiveRange: nil) == nil)
            #expect(editor.string == "Body 456\n")
        }
    }

    @Test func markdownHeaderClosingRepairKeepsTheBodyVisible() async throws {
        try await recoveryQualityAcrossEditorFormats(type: .markdownText,
            prefix: "---\ntitle: 😀\n", closer: "---\n", suffix: "\n# Body\n")
    }

    @Test func markdownMetadataRecoverySupportsUndo() async throws {
        try await recoveryQualityAcrossEditorFormats(type: .markdownText,
            prefix: "---\ntitle: 😀\ntags: [one", closer: "]", suffix: "\n---\n\n# Body\n")
    }

    @Test(arguments: [
        (UTType.latex, "Unrelated 😀 paragraph.\n\\begin{align}x\n", "\\end{align}", ""),
        (.json, #"{"note":"😀","items":[1"#, "]}", ""),
        (.cssText, "/* 😀 */ body { color: red; ", "}", ""),
        (.dotSource, "digraph G { a -> b; ", "}", ""),
        (.pl0Source, "var x; begin x := (1+2", ")", "end."),
        (.pascalSource, "program Demo {😀} ", ";", "begin end."),
        (.pascalSource, "program Demo; begin case 1 ", "of ", "1: writeln(1) end end."),
        (.asciiDocSource, "= Title 😀\n\nA *broken", "*", "\n"),
        (.asciiDocSource, "= Title\n\n----\ncode\n", "----\n", ""),
        (.orgSource, "* TODO Title 😀\n\nA *broken", "*", "\n"),
        (.orgSource, "* Title\n\n#+begin_src swift\nlet x = 1\n", "#+end_src\n", ""),
        (.orgSource, "* Title\n:PROPERTIES:\n:ID: one\n", ":END:\n", ""),
    ])
    func recoveryQualityAcrossEditorFormats(type: UTType, prefix: String, closer: String, suffix: String) async throws {
        let broken = prefix + suffix
        let restored = prefix + closer + suffix
        let ghost = closer.replacingOccurrences(of: "\r\n", with: "↵")
            .replacingOccurrences(of: "\r", with: "↵").replacingOccurrences(of: "\n", with: "↵")
        let offset = prefix.utf16.count
        try await withRecoveryWindow(type, restored) { model, editor, _ in
            editor.insertText("", replacementRange: NSRange(location: offset, length: closer.utf16.count))
            try await waitForRecovery { model.languageAnalysis?.revision.rawValue == model.textRevision }
            let analysis = try #require(model.languageAnalysis)
            let fix = try #require(model.suggestedReplacements.first { $0.value == closer }?.key,
                                   "\(type): \(model.suggestedReplacements.values)")
            #expect(fix.range.location == offset && fix.range.length == 0)
            #expect(analysis.diagnostics.contains { $0.id == fix.diagnosticID })
            try await waitForRecovery {
                editor.recoveryInsertions.map(\.spelling) == [ghost]
                    && editor.recoveryInsertions.allSatisfy { $0.offset == offset }
            }
            #expect(editor.string == broken)
            editor.breakUndoCoalescing()
            model.applySuggestedFix(fix, revision: analysis.revision.rawValue)
            try await waitForRecovery {
                editor.string == restored && model.languageAnalysis?.revision.rawValue == model.textRevision
                    && model.problemCount == 0 && editor.recoveryInsertions.isEmpty
            }
            let undo = try #require(editor.undoManager)
            undo.undo()
            try await waitForRecovery {
                editor.string == broken && model.languageAnalysis?.revision.rawValue == model.textRevision
                    && model.problemCount > 0 && !editor.recoveryInsertions.isEmpty
            }
            // The old fix has the same spelling and position after undo,
            // but belongs to the revision before we applied it.
            model.applySuggestedFix(fix, revision: analysis.revision.rawValue)
            #expect(model.sourceReplacementRequest == nil)
            if type == .json {
                // Typing the inner closer must shorten the outer repair and
                // move its ghost to the new EOF before the final keystroke.
                editor.insertText("]", replacementRange: NSRange(location: offset, length: 0))
                try await waitForRecovery {
                    model.languageAnalysis?.revision.rawValue == model.textRevision
                        && Array(model.suggestedReplacements.values) == ["}"]
                        && editor.recoveryInsertions.map(\.spelling) == ["}"]
                        && editor.recoveryInsertions.first?.offset == offset + 1
                }
                editor.insertText("}", replacementRange: NSRange(location: offset + 1, length: 0))
            } else {
                editor.insertText(closer, replacementRange: NSRange(location: offset, length: 0))
            }
            try await waitForRecovery {
                model.languageAnalysis?.revision.rawValue == model.textRevision && model.problemCount == 0
                    && model.suggestedReplacements.isEmpty && editor.recoveryInsertions.isEmpty
            }
            #expect(model.textSnapshot() == restored)
        }
    }

    @Test(arguments: [
        (UTType.cssText, "/* 😀 */ body { color red; }", "/* 😀 */ body { color :red; }", ":", "red"),
        (.dotSource, "graph G { a -> b; }", "graph G { a -- b; }", "--", "->"),
        (.cssText, "body { color: red; })", "body { color: red; }", "", ")"),
        (.dotSource, "digraph G { a -> b; }]", "digraph G { a -> b; }", "", "]"),
    ])
    func declarationAndEdgeRepairsPreserveSurroundingSource(
        type: UTType, broken: String, restored: String, replacement: String, marker: String
    ) async throws {
        try await withRecoveryWindow(type, restored) { model, editor, _ in
            editor.insertText(broken, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            try await waitForRecovery { model.languageAnalysis?.revision.rawValue == model.textRevision }
            let analysis = try #require(model.languageAnalysis)
            let fix = try #require(model.suggestedReplacements.first { $0.value == replacement }?.key)
            let location = (broken as NSString).range(of: marker).location
            #expect(fix.range.location == location)
            #expect(fix.range.length == (replacement.isEmpty ? 1 : type == .cssText ? 0 : 2))
            editor.breakUndoCoalescing()
            model.applySuggestedFix(fix, revision: analysis.revision.rawValue)
            try await waitForRecovery {
                editor.string == restored && model.languageAnalysis?.revision.rawValue == model.textRevision
                    && model.problemCount == 0
            }
            let undo = try #require(editor.undoManager)
            undo.undo()
            try await waitForRecovery {
                editor.string == broken && model.languageAnalysis?.revision.rawValue == model.textRevision
                    && model.problemCount > 0
            }
            model.applySuggestedFix(fix, revision: analysis.revision.rawValue)
            #expect(model.sourceReplacementRequest == nil)
            editor.insertText(replacement, replacementRange: NSRange(location: location, length: fix.range.length))
            try await waitForRecovery {
                model.languageAnalysis?.revision.rawValue == model.textRevision
                    && model.problemCount == 0 && editor.recoveryInsertions.isEmpty
            }
            #expect(model.textSnapshot() == restored)
        }
    }

    @Test func brokenGrammarRuleKeepsTheFollowingProduction() async throws {
        let source = "<start> ::= \"a\"\n<keep> ::= \"b\""
        try await withRecoveryWindow(.grammarSource, source) { model, editor, _ in
            let definition = (source as NSString).range(of: "::=")
            editor.insertText("", replacementRange: definition)
            try await waitForRecovery { model.languageAnalysis?.revision.rawValue == model.textRevision }
            let diagnostic = try #require(model.languageAnalysis?.diagnostics.first)
            #expect(diagnostic.message.contains("definition operator"))
            #expect(model.lineAndColumn(at: diagnostic.range.location).line == 1)
            let keep = (editor.string as NSString).range(of: "keep")
            #expect(model.languageAnalysis?.tokens.contains {
                $0.range.location <= keep.location && $0.range.upperBound >= NSMaxRange(keep)
            } == true)
            #expect(model.suggestedReplacements.isEmpty)
            #expect(editor.recoveryInsertions.isEmpty)
            editor.insertText("::=", replacementRange: NSRange(location: definition.location, length: 0))
            try await waitForRecovery { model.languageAnalysis?.revision.rawValue == model.textRevision }
            #expect(model.problemCount == 0)
            #expect(editor.string == source)
        }
    }

    @Test func unfinishedMarkdownEmphasisStaysLocalToItsParagraph() async throws {
        let source = "Text **draft**\n\nOther **bold**"
        try await withRecoveryWindow(.markdownText, source) { model, editor, root in
            let web = try #require(descendant(WKWebView.self, in: root))
            let closer = NSRange(location: "Text **draft".utf16.count, length: 2)
            editor.insertText("", replacementRange: closer)
            try await waitForRecovery {
                model.languageAnalysis?.revision.rawValue == model.textRevision
            }
            try await waitForMarkdown(web, bold: ["bold"], first: "Text **draft")
            #expect(model.problemCount == 0 && model.suggestedReplacements.isEmpty)
            #expect(editor.recoveryInsertions.isEmpty)
            editor.insertText("**", replacementRange: NSRange(location: closer.location, length: 0))
            try await waitForMarkdown(web, bold: ["draft", "bold"], first: "Text draft")
            #expect(editor.string == source)
        }
    }

    @Test func markdownTableQuickFixPreservesTextAndSupportsUndo() async throws {
        let prefix = "😀\r\n\r\n| A | B | C |\r\n| --- | --- | --- |\r\n"
        let broken = prefix + "| 潮\\|literal |  \r\n"
        let restored = prefix + "| 潮\\|literal |  |  |  \r\n"
        try await withRecoveryWindow(.markdownText, restored) { model, editor, _ in
            editor.insertText(broken, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            try await waitForRecovery { model.languageAnalysis?.revision.rawValue == model.textRevision }
            let analysis = try #require(model.languageAnalysis)
            let diagnostic = try #require(analysis.diagnostics.first)
            #expect(diagnostic.severity == .information)
            let fix = try #require(model.suggestedReplacements.first { $0.value == "  |  |" }?.key)
            #expect(fix.diagnosticID == diagnostic.id)
            #expect(fix.range.length == 0)
            try await waitForRecovery { editor.recoveryInsertions.map(\.spelling) == ["  |  |"] }
            #expect(editor.string == broken)
            editor.breakUndoCoalescing()
            model.applySuggestedFix(fix, revision: analysis.revision.rawValue)
            try await waitForRecovery { editor.string == restored && model.languageAnalysis?.revision.rawValue == model.textRevision && model.problemCount == 0 }
            let undo = try #require(editor.undoManager)
            undo.undo()
            try await waitForRecovery { editor.string == broken && model.languageAnalysis?.revision.rawValue == model.textRevision && model.problemCount == 1 }
            model.applySuggestedFix(fix, revision: analysis.revision.rawValue)
            #expect(model.sourceReplacementRequest == nil)
            editor.insertText("  |  |", replacementRange: NSRange(location: fix.range.location, length: 0))
            try await waitForRecovery { model.languageAnalysis?.revision.rawValue == model.textRevision && model.problemCount == 0 && editor.recoveryInsertions.isEmpty }
            #expect(editor.string == restored)
        }
    }

    @Test func misplacedPascalColonRepairPreservesOrderErrorAndSupportsUndo() async throws {
        let clean = "{😀} program D; var count: integer; procedure P; begin end; begin count := 1 end."
        let broken = "{😀} program D; procedure P; begin end; var count integer; begin count := 1 end."
        let repaired = broken.replacingOccurrences(of: "count integer", with: "count :integer")
        try await withRecoveryWindow(.pascalSource, clean) { model, editor, _ in
            editor.insertText(broken, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            try await waitForRecovery { model.languageAnalysis?.revision.rawValue == model.textRevision }
            let analysis = try #require(model.languageAnalysis)
            #expect(model.problemCount == 2)
            let issue = try #require(analysis.diagnostics.last)
            #expect(issue.message == "Missing ':' in variable declaration.")
            let fix = try #require(model.suggestedReplacements.first { $0.value == ":" }?.key)
            #expect(fix.diagnosticID == issue.id)
            #expect(fix.diagnosticID != analysis.diagnostics.first?.id)
            #expect(fix.range.location == (broken as NSString).range(of: "integer").location)
            try await waitForRecovery { editor.recoveryInsertions.map(\.spelling) == [":"] }
            #expect(editor.string == broken)
            editor.breakUndoCoalescing()
            model.applySuggestedFix(fix, revision: analysis.revision.rawValue)
            try await waitForRecovery {
                editor.string == repaired && model.languageAnalysis?.revision.rawValue == model.textRevision
                    && model.problemCount == 1 && editor.recoveryInsertions.isEmpty
            }
            #expect(model.languageAnalysis?.diagnostics.first?.message.contains("Variable declarations must precede") == true)
            editor.setSelectedRange((repaired as NSString).range(of: "count :="))
            #expect(await model.goToDefinition())
            #expect(model.revealRequest?.range.location == (repaired as NSString).range(of: "count :").location)
            let undo = try #require(editor.undoManager)
            undo.undo()
            try await waitForRecovery {
                editor.string == broken && model.languageAnalysis?.revision.rawValue == model.textRevision
                    && model.problemCount == 2
            }
            model.applySuggestedFix(fix, revision: analysis.revision.rawValue)
            #expect(model.sourceReplacementRequest == nil)
            editor.insertText(clean, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            try await waitForRecovery {
                model.languageAnalysis?.revision.rawValue == model.textRevision && model.problemCount == 0
                    && editor.recoveryInsertions.isEmpty
            }
            #expect(model.format.id == "pascal")
        }
    }

    private func waitForMarkdown(_ web: WKWebView, bold: [String], first: String) async throws {
        let script = "[document.querySelector('p')?.innerText, ...Array.from(document.querySelectorAll('strong'), e => e.innerText)]"
        for _ in 0..<200 {
            if let actual = try? await web.evaluateJavaScript(script) as? [String],
               actual == [first] + bold { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        let actual = try await web.evaluateJavaScript(script)
        Issue.record("Expected \([first] + bold), got \(String(describing: actual))")
    }

    private func withRecoveryWindow(_ type: UTType, _ source: String,
                                    run: @MainActor (EditorModel, EditorNSTextView, NSView) async throws -> Void) async throws {
        let document = ModEditDocument()
        try document.read(from: Data(source.utf8), ofType: type.identifier)
        document.makeWindowControllers()
        let controller = try #require(document.windowControllers.first as? ModEditWindowController)
        let window = try #require(controller.window)
        defer { document.updateChangeCount(.changeCleared); window.close() }
        let model = controller.model
        model.showProblems = true
        model.showPreview = type == .markdownText
        controller.showWindow(nil)
        let root = try #require(window.contentView)
        root.layoutSubtreeIfNeeded()
        let editor = try #require(descendant(EditorNSTextView.self, in: root))
        try #require(window.makeFirstResponder(editor))
        try await waitForRecovery { model.languageAnalysis?.revision.rawValue == model.textRevision }
        try #require(model.problemCount == 0)
        try await run(model, editor, root)
    }

    private func waitForRecovery(_ ready: () -> Bool,
                                 sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<200 {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        try #require(ready(), sourceLocation: sourceLocation)
    }
}
