import AppKit
import Foundation
import IncrementalParsing
import LanguageTooling
import Testing
import UniformTypeIdentifiers
@testable import ModEditCore
@testable import ModEditAppKit

@MainActor
struct PascalEditorTrialTests {
    private var exampleURL: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples/PascalTrial/ScopedCounter.pas")
    }

    @Test func adapterOwnsPresentationAndDelegatesAllLanguagePolicy() throws {
        let provider = try #require(FormatRegistry.standard.provider(withID: "pascal"))
        let format = provider.documentFormat
        #expect(format.id == provider.descriptor.id)
        #expect(format.fileExtensions == provider.descriptor.fileExtensions)
        #expect(format.highlightRules.isEmpty)
        #expect(format.scanner == nil)
        #expect(format.usesProviderHighlighting)
        #expect(!format.supportsPreview)
        #expect(provider.descriptor.distribution == .externalLanguageKit)
        #expect(FormatRegistry.standard.format(for: .pascalSource).id == "pascal")
    }

    @Test func exampleUsesSharedCompletionAndScopeNavigation() async throws {
        let source = try String(contentsOf: exampleURL, encoding: .utf8)
        let provider = try #require(FormatRegistry.standard.provider(withID: "pascal"))
        let session = provider.makeToolingSession(documentURI: exampleURL.absoluteString)
        let result = try await session.analyze(.init(text: source, revision: .init(1)), change: nil)
        #expect(result.diagnostics.isEmpty)
        #expect(result.tokens.contains { $0.classification == "keyword" })
        let text = source as NSString
        let map = SourceLineMap(source)
        let localUse = map.position(of: text.range(of: "Count := Value").location)
        let local = try await session.definition(at: localUse)
        let localDeclaration = text.range(of: "var Count", options: .backwards).location + 4
        #expect(local?.uri == exampleURL.absoluteString)
        #expect(local?.range.start == map.position(of: localDeclaration))
        let globalUse = map.position(of: text.range(of: "Count + Step", options: .backwards).location)
        let global = try await session.definition(at: globalUse)
        #expect(global?.range.start == map.position(of: text.range(of: "var Count").location + 4))
        let localItems = try await session.completions(at: localUse)
        let globalItems = try await session.completions(at: globalUse)
        #expect(localItems.contains { $0.label == "Value" })
        #expect(!globalItems.contains { $0.label == "Value" })
        #expect(try await session.hover(at: localUse)?.contents.contains("Count") == true)
        #expect(try await session.references(at: localUse).count >= 2)
    }

    @Test func recordFieldsNavigateThroughTheUnchangedEditorAdapter() async throws {
        let url = exampleURL.deletingLastPathComponent().appendingPathComponent("Records.pas")
        let source = try String(contentsOf: url, encoding: .utf8)
        let provider = try #require(FormatRegistry.standard.provider(withID: "pascal"))
        let session = provider.makeToolingSession(documentURI: url.absoluteString)
        let analysis = try await session.analyze(.init(text: source, revision: .init(1)), change: nil)
        #expect(analysis.diagnostics.isEmpty)
        let text = source as NSString
        let map = SourceLineMap(source)
        let left = text.range(of: "Value: integer").location
        let right = text.range(of: "Value: integer", options: .backwards).location
        for (needle, expected) in [("a.Value :=", left), ("b.Value;", right),
                                    ("Child.Value", left), ("destination.Value", left), ("source.Value", right)] {
            let location = text.range(of: needle).location + needle.prefix { $0 != "." }.utf16.count + 1
            let definition = try await session.definition(at: map.position(of: location))
            #expect(definition?.uri == url.absoluteString)
            #expect(definition?.range.start == map.position(of: expected))
            #expect(try await session.hover(at: map.position(of: location))?.contents == "field Value")
        }
    }

    @Test func typedAccessUsesTheUnchangedEditorNavigationCommand() async throws {
        let url = exampleURL.deletingLastPathComponent().appendingPathComponent("TypedAccess.pas")
        let source = try String(contentsOf: url, encoding: .utf8)
        let document = EditorDocument()
        document.setText(source)
        let model = EditorModel(document: document)
        model.setFormat(PascalFormat())
        let coordinator = EditorTextView.Coordinator(model: model)
        let view = NSTextView()
        view.string = source
        coordinator.attach(to: view)
        let declaration = (source as NSString).range(of: "Value: integer").location
        for access in ["items[i].Value", "node^.Value", "grid[i,j].Value", "grid[i][j].Value"] {
            let location = (source as NSString).range(of: access).location + access.utf16.count - 5
            view.setSelectedRange(NSRange(location: location, length: 0))
            #expect(await model.goToDefinition())
            #expect(model.revealRequest?.range.location == declaration)
            #expect(model.revealRequest?.range.length == 5)
        }
        #expect(view.string == source)
        #expect(model.problemCount == 0)
    }

    @Test(arguments: [false, true])
    func goToFieldDefinitionWorksWithVisibleSyntaxProblems(extraToken: Bool) async throws {
        let source = "{😀} program Demo; type R = record Value: integer end; var x: R; begin "
            + (extraToken ? "x.+Value" : "x.Value") + " := 1 end" // Missing final period too.
        // Use one error per case: the recovery budget is deliberately unchanged.
        let text = extraToken ? source + "." : source
        let document = EditorDocument()
        document.setText(text)
        let model = EditorModel(document: document)
        model.setFormat(PascalFormat())
        let coordinator = EditorTextView.Coordinator(model: model)
        let view = NSTextView()
        view.string = text
        coordinator.attach(to: view)
        let use = (text as NSString).range(of: "Value :=").location
        view.setSelectedRange(NSRange(location: use, length: 0))
        await model.refreshLanguageDiagnostics()
        #expect(model.problemCount > 0)
        #expect(await model.goToDefinition())
        #expect(model.revealRequest?.range.location == (text as NSString).range(of: "Value: integer").location)
        #expect(model.revealRequest?.range.length == 5)
    }

    @Test(arguments: ["items[1].", "node^.Va"])
    func receiverCompletionUsesTheUnchangedEditorCommand(access: String) async throws {
        let source = "program Demo; type R = record Value: integer end; "
            + "var items: array[1..2] of R; node: ^R; begin " + access
        let document = EditorDocument()
        document.setText(source)
        let model = EditorModel(document: document)
        model.setFormat(PascalFormat())
        let coordinator = EditorTextView.Coordinator(model: model)
        let view = NSTextView()
        view.string = source
        coordinator.attach(to: view)
        view.setSelectedRange(NSRange(location: (source as NSString).length, length: 0))
        let suggestions = await model.completionSuggestions()
        #expect(suggestions.map { $0.item.label } == ["Value"])
        let value = try #require(suggestions.first)
        model.acceptCompletion(value)
        coordinator.fulfillSourceReplacementRequest()
        #expect(view.string == source + (access.hasSuffix("Va") ? "lue" : "Value"))
    }

    @Test func ordinaryCompleteCommandFollowsTheCaretWithoutEditingSource() async throws {
        let source = "program Demo; var count: integer; begin if count = 1 then count := 1 end."
        let document = EditorDocument()
        document.setText(source)
        let model = EditorModel(document: document)
        model.setFormat(PascalFormat())
        let coordinator = EditorTextView.Coordinator(model: model)
        let view = NSTextView()
        view.string = source
        coordinator.attach(to: view)
        for (location, required, excluded) in [
            (0, ["program"], ["count", "begin", "if"]),
            ((source as NSString).range(of: "if count").location, ["count", "if", "while"], ["program", "var"]),
            ((source as NSString).range(of: "then").location, ["then"], ["begin", "program", "count"]),
            (source.utf16.count, [], ["program", "count", "begin"])
        ] {
            view.setSelectedRange(NSRange(location: location, length: 0))
            let labels = await model.completionSuggestions().map { $0.item.label }
            for name in required { #expect(labels.contains(name)) }
            for name in excluded { #expect(!labels.contains(name)) }
        }
        #expect(view.string == source)
        #expect(model.textSnapshot() == source)
    }

    @Test func reportedSyntaxFormsAndDeclarationOrderReachProblemsUnchanged() async throws {
        for (source, broken) in [
            ("program D; type R = record Name: string[50]; Scores: array[-2..2] of real end; "
             + "var item: R; begin writeln(item.Name:12, item.Scores[-2]:0:1) end.", false),
            ("program D; var grade: char; begin case grade of 'A', 'B': writeln('Good'); "
             + "else writeln('Other'); end end.", false),
            ("{😀} program D; procedure P; begin end; var x: integer; begin end.", true)
        ] {
            let document = EditorDocument()
            document.setText(source)
            let model = EditorModel(document: document)
            model.setFormat(PascalFormat())
            await model.refreshLanguageDiagnostics()
            #expect((model.problemCount > 0) == broken)
            if broken {
                let issue = try #require(model.languageAnalysis?.diagnostics.first)
                #expect(issue.range.location == (source as NSString).range(of: "var x").location)
                #expect(issue.expected == ["begin", "function", "procedure"])
                #expect(issue.message.contains("Variable declarations must precede procedure and function"))
                #expect(model.languageAnalysis?.recoveryEdits.isEmpty == true)
            }
        }
    }

    @Test func misplacedTypeHasAFocusedProblemWithoutAGuessedRepair() async throws {
        let source = "{😀} program D; var x: integer; type T = integer; begin end."
        let document = EditorDocument()
        document.setText(source)
        let model = EditorModel(document: document)
        model.setFormat(PascalFormat())
        await model.refreshLanguageDiagnostics()
        #expect(model.problemCount == 1)
        let issue = try #require(model.languageAnalysis?.diagnostics.first)
        #expect(issue.message == "Type declarations must precede the var section in this block.")
        #expect(issue.range.location == (source as NSString).range(of: "type T").location)
        #expect(model.languageAnalysis?.recoveryEdits.isEmpty == true)
    }

    @Test func navigationContinuesPastAMisplacedSectionWithoutEditingSource() async throws {
        let source = "{😀} program D; procedure P; begin end; var value: integer; begin value := 1 end."
        let document = EditorDocument()
        document.setText(source)
        let model = EditorModel(document: document)
        model.setFormat(PascalFormat())
        let coordinator = EditorTextView.Coordinator(model: model)
        let view = NSTextView()
        view.string = source
        coordinator.attach(to: view)
        view.setSelectedRange((source as NSString).range(of: "value :="))
        await model.refreshLanguageDiagnostics()
        #expect(model.problemCount == 1)
        #expect(model.languageAnalysis?.recoveryEdits.isEmpty == true)
        #expect(await model.goToDefinition())
        #expect(model.revealRequest?.range.location == (source as NSString).range(of: "value: integer").location)
        #expect(view.string == source)
        #expect(model.textSnapshot() == source)
        #expect(model.problemCount == 1)
    }

    @Test func memberCommandsContinuePastMisplacedDeclarations() async throws {
        let source = "{😀} program D; type R = record Value: integer end; procedure P; begin end; "
            + "var item: R; begin item.Value := 1 end."
        let document = EditorDocument()
        document.setText(source)
        let model = EditorModel(document: document)
        model.setFormat(PascalFormat())
        let coordinator = EditorTextView.Coordinator(model: model)
        let view = NSTextView()
        view.string = source
        coordinator.attach(to: view)
        view.setSelectedRange((source as NSString).range(of: "Value :="))
        await model.refreshLanguageDiagnostics()
        #expect(model.problemCount == 1)
        let suggestions = await model.completionSuggestions()
        #expect(suggestions.map { $0.item.label } == ["Value"])
        #expect(await model.goToDefinition())
        #expect(model.revealRequest?.range.location == (source as NSString).range(of: "Value: integer").location)
        #expect(model.textSnapshot() == source)
        #expect(model.problemCount == 1)
    }

    @Test func unknownRecordFieldUsesTheExistingProblemsAndCompletionLoop() async throws {
        let source = "{😀} program Demo; type R = record Value: integer end; var item: R; begin item.Missing := 1 end."
        let document = EditorDocument()
        document.setText(source)
        let model = EditorModel(document: document)
        model.setFormat(PascalFormat())
        let coordinator = EditorTextView.Coordinator(model: model)
        let view = NSTextView()
        view.string = source
        coordinator.attach(to: view)
        await model.refreshLanguageDiagnostics()
        #expect(!model.showWorkbench)
        #expect(model.problemCount == 1)
        let issue = try #require(model.languageAnalysis?.diagnostics.first)
        let missing = (source as NSString).range(of: "Missing")
        #expect(issue.message == "Unknown Pascal record field 'Missing'.")
        #expect(issue.range == SourceRange(location: missing.location, length: missing.length))
        #expect(model.languageAnalysis?.recoveryEdits.isEmpty == true)
        // Selecting the unknown name lets the existing completion command
        // replace it with a member of the same receiver, without a guessed fix.
        view.setSelectedRange(missing)
        let suggestions = await model.completionSuggestions()
        let value = try #require(suggestions.first { $0.item.label == "Value" })
        model.acceptCompletion(value)
        coordinator.fulfillSourceReplacementRequest()
        await model.refreshLanguageDiagnostics()
        #expect(view.string == source.replacingOccurrences(of: "Missing", with: "Value"))
        #expect(model.problemCount == 0)
    }

    @Test(arguments: [false, true])
    func declarationPlacementUsesPascalRatherThanPL0(inline: Bool) async throws {
        let source = inline ? "program Test;\nbegin\n var i: Integer;\nend."
            : "program Test;\nvar i: Integer;\nbegin\nend."
        let provider = try #require(FormatRegistry.standard.provider(withID: "pascal"))
        let result = try await provider.makeToolingSession().analyze(.init(text: source, revision: .init(1)), change: nil)
        #expect(result.languageID == "pascal")
        #expect(result.diagnostics.isEmpty == !inline)
        // No unrelated PL/0 assignment/period repairs at the program heading.
        for edit in result.recoveryEdits {
            switch edit.action {
            case .insert(_, let offset): #expect(offset >= "program Test;".utf16.count)
            case .replace(_, let range, _), .delete(_, let range), .skip(_, let range):
                #expect(range.location >= "program Test;".utf16.count)
            }
        }
    }

    @Test func sourceCanBeSavedAndReopenedWithoutAPascalDocumentSubclass() async throws {
        let source = try String(contentsOf: exampleURL, encoding: .utf8)
        let store = InMemoryFormatPreferenceStore()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pas")
        defer { try? FileManager.default.removeItem(at: url) }
        let document = ModEditDocument(registry: .standard, formatStore: store)
        try document.read(from: Data(source.utf8), ofType: UTType.pascalSource.identifier)
        #expect(document.buffer.currentFormat.id == "pascal")
        try await document.saveForFormatTest(to: url, ofType: UTType.pascalSource.identifier)
        let reopened = ModEditDocument(registry: .standard, formatStore: store)
        try reopened.read(from: url, ofType: UTType.pascalSource.identifier)
        #expect(reopened.buffer.currentFormat.id == "pascal")
        #expect(reopened.buffer.snapshot().text == source)
    }
}
