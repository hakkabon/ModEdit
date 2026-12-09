import ModEditCore
import IncrementalParsing
import LanguageTooling

struct CachedIslandProvider: LanguageToolingProvider {
    let base: any LanguageToolingProvider
    init(_ base: any LanguageToolingProvider) { self.base = base }
    var descriptor: LanguageProviderDescriptor { base.descriptor }
    func makeToolingSession() -> any LanguageToolingSession {
        CachedIslandSession(base.makeToolingSession())
    }
}

private actor CachedIslandSession: LanguageToolingSession {
    let session: any LanguageToolingSession
    var analyzed: SourceSnapshot?
    var cached: LanguageProviderAnalysis?
    init(_ session: any LanguageToolingSession) { self.session = session }

    func analyze(_ snapshot: SourceSnapshot, change: SourceChange?) async throws -> LanguageProviderAnalysis {
        if let analyzed, let cached, analyzed.text.utf8.elementsEqual(snapshot.text.utf8) {
            return .init(languageID: cached.languageID, revision: snapshot.revision,
                         artifact: cached.artifact, tokens: cached.tokens, diagnostics: cached.diagnostics,
                         recoveryEdits: cached.recoveryEdits, embeddedRegions: cached.embeddedRegions)
        }
        var transition = change
        if let analyzed, let change, analyzed.revision != change.before.revision {
            transition = try SourceEditBatch(baseRevision: analyzed.revision, resultRevision: snapshot.revision,
                                             replacements: change.replacements).applying(to: analyzed)
        }
        let result = try await session.analyze(snapshot, change: transition)
        analyzed = snapshot
        cached = result
        return result
    }

    func completions(at p: ToolingPosition) async throws -> [ToolingCompletionItem] { try await session.completions(at: p) }
    func definition(at p: ToolingPosition) async throws -> ToolingLocation? { try await session.definition(at: p) }
    func references(at p: ToolingPosition) async throws -> [ToolingLocation] { try await session.references(at: p) }
    func references(at p: ToolingPosition, includeDeclaration: Bool) async throws -> [ToolingLocation] { try await session.references(at: p, includeDeclaration: includeDeclaration) }
    func prepareRename(at p: ToolingPosition) async throws -> ToolingRenameTarget? { try await session.prepareRename(at: p) }
    func rename(at p: ToolingPosition, to newName: String) async throws -> [ToolingTextEdit] { try await session.rename(at: p, to: newName) }
    func hover(at p: ToolingPosition) async throws -> ToolingHover? { try await session.hover(at: p) }
    func semanticTokens() async throws -> ToolingSemanticTokensResult { try await session.semanticTokens() }
    func format(_ snapshot: SourceSnapshot) async throws -> String { try await session.format(snapshot) }
    func previewHTML(_ snapshot: SourceSnapshot) async throws -> String? { try await session.previewHTML(snapshot) }
}
