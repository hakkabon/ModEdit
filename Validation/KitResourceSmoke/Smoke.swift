import Foundation
import IncrementalParsing
import LanguageTooling
import PL0Language
import BibTeXLanguage
import YAMLMetadata
import AsciiDocLanguage
import OrgLanguage

@main struct Smoke {
    static func main() async throws {
        print("App bundle:", Bundle.main.bundleURL.path)
        let cases: [(any LanguageToolingProvider, String)] = [
            (PL0Provider(), "var x; begin x := 1 end."),
            (BibTeXProvider(), "@book{key,title={Title}}"),
            (YAMLMetadataProvider(), "title: Trial\n"),
            (AsciiDocProvider(), "= Title\n\nBody\n"),
            (OrgProvider(), "* Title\n\nBody\n")
        ]
        for (provider, source) in cases {
            let result = try await provider.makeToolingSession().analyze(.init(text: source, revision: .init(1)))
            precondition(!result.tokens.isEmpty, provider.descriptor.id)
            print("Loaded grammar:", provider.descriptor.id)
        }
        print("All five kits loaded from app resources.")
    }
}
