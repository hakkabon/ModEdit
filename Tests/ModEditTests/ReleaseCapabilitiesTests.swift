import Foundation
import Testing
import IncrementalParsing
import LanguageTooling
@testable import ModEditCore
@testable import ModEditAppKit

/// The published table must change with the installed providers, rather than
/// silently promising a feature removed by an adapter or dependency update.
struct ReleaseCapabilitiesTests {
    private struct Snapshot: Decodable {
        let schemaVersion: Int
        let formats: [Format]
    }
    private struct Format: Decodable {
        let id: String
        let preview: String
        let hybrid: Bool
        let diagnostics: Bool
        let recovery: Bool
        let semantics: Bool
        let formatting: Bool
        let highlighting: Bool
        let completion: Bool
        let definition: Bool
        let inspector: String
        let syntaxEditing: Bool
        let providerPreview: Bool
        let incrementalAnalysis: Bool
        let embeddedLanguages: Bool
        let compilation: Bool
        let execution: Bool
    }

    @Test @MainActor func releaseMatrixMatchesInstalledProviders() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let snapshot = try JSONDecoder().decode(Snapshot.self,
            from: Data(contentsOf: root.appendingPathComponent("Release/EditorCapabilities.json")))
        #expect(snapshot.schemaVersion == 2)
        let registry = FormatRegistry.standard
        #expect(Set(snapshot.formats.map(\.id)) == Set(registry.allProviders.map(\.descriptor.id)))
        #expect(Set(snapshot.formats.map(\.id)).count == snapshot.formats.count)
        for row in snapshot.formats {
            let provider = try #require(registry.provider(withID: row.id))
            let capabilities = provider.descriptor.capabilities
            #expect(provider.documentFormat.supportsPreview == (row.preview != "none"), "\(row.id): preview")
            #expect(provider.documentFormat.supportsRenderedEditing == row.hybrid, "\(row.id): hybrid editing")
            #expect(capabilities.contains(.diagnostics) == row.diagnostics, "\(row.id): diagnostics")
            #expect(capabilities.contains(.recovery) == row.recovery, "\(row.id): recovery")
            #expect(capabilities.contains(.semantics) == row.semantics, "\(row.id): semantics")
            #expect(capabilities.contains(.formatting) == row.formatting, "\(row.id): formatting")
            #expect(capabilities.contains(.syntaxHighlighting) == row.highlighting, "\(row.id): highlighting")
            #expect(capabilities.contains(.preview) == row.providerPreview, "\(row.id): provider preview API")
            #expect(capabilities.contains(.incrementalAnalysis) == row.incrementalAnalysis, "\(row.id): incremental analysis")
            #expect(capabilities.contains(.embeddedLanguages) == row.embeddedLanguages, "\(row.id): embedded languages")
            #expect(capabilities.contains(.compilation) == row.compilation, "\(row.id): compilation")
            #expect(capabilities.contains(.execution) == row.execution, "\(row.id): execution")
            let document = EditorDocument()
            let model = EditorModel(document: document)
            model.setFormat(provider.documentFormat)
            #expect(model.supportsCompletion == row.completion, "\(row.id): native completion")
            #expect(model.supportsDefinition == row.definition, "\(row.id): native definition")
            #expect(model.supportsInspector == (row.inspector != "none"), "\(row.id): inspector")
            #expect(model.supportsSyntaxEditing == row.syntaxEditing, "\(row.id): source structure commands")
            #expect(model.supportsProblems == row.diagnostics, "\(row.id): Problems")
            #expect(model.canFormatDocument == row.formatting, "\(row.id): Format command")
        }
    }

    @Test(arguments: ["pl0", "pascal", "markdown", "latex"])
    func advertisedQueriesReachRealLanguageBindings(id: String) async throws {
        let source: String = switch id {
        case "pl0": "var answer; begin answer := 1 end."
        case "pascal": "program Demo; var answer: integer; begin answer := 1 end."
        case "markdown": "[go][answer]\n\n[answer]: /guide"
        default: #"\label{answer} See \ref{answer}"#
        }
        let provider = try #require(FormatRegistry.standard.provider(withID: id))
        let session = provider.makeToolingSession(documentURI: "file:///audit")
        _ = try await session.analyze(.init(text: source, revision: .init(1)), change: nil)
        let text = source as NSString
        let map = SourceLineMap(source)
        let use = text.range(of: id == "markdown" ? "go" : "answer", options: .backwards).location
        let declaration = text.range(of: "answer", options: id == "markdown" ? .backwards : []).location
        #expect(provider.supportsDefinition)
        let target = try await session.definition(at: map.position(of: use))
        #expect(target?.uri == "file:///audit")
        #expect(target?.range.start == map.position(of: declaration))
        if provider.supportsCompletion {
            let caret = id == "markdown" ? text.range(of: "answer").location + 6 : use
            let items = try await session.completions(at: map.position(of: caret))
            #expect(items.contains { $0.label == "answer" })
        }
    }

    @Test @MainActor func unavailableNativeQueriesDoNotInvokeUnsupportedSessions() async throws {
        for provider in FormatRegistry.standard.allProviders {
            let document = EditorDocument()
            document.setText("source")
            let model = EditorModel(document: document)
            model.setFormat(provider.documentFormat)
            if !provider.supportsCompletion { #expect(await model.completionSuggestions().isEmpty) }
            if !provider.supportsDefinition { #expect(await model.goToDefinition() == false) }
            #expect(model.languageAnalysis?.languageID == nil)
        }
    }
}
