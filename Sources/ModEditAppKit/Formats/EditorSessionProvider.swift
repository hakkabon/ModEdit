import IncrementalParsing
import LanguageTooling

/// Bind the document lifecycle to the exact session whose optional inspection
/// query the editor retains. Never create a second parser for an inspector.
struct EditorSessionProvider: LanguageToolingProvider {
    let descriptor: LanguageProviderDescriptor
    let session: any LanguageToolingSession
    func makeToolingSession() -> any LanguageToolingSession { session }
}
