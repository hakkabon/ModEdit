import PL0Experiments
import Foundation
import PL0Language
import Testing
@testable import ModEditCore
@testable import ModEditAppKit

@Suite("PL/0 workbench adapter", .serialized)
struct PL0WorkbenchAdapterTests {
    @Test func projectsEngineResultsWithoutOwningParserStateInTheView() async {
        let adapter = PL0WorkbenchAdapter(engine: .referenceLL)
        let analysis = await adapter.analyze(SourceSnapshot(
            version: 1, text: "var x; begin x := 1 end."))

        #expect(analysis.parse.version == 1)
        #expect(analysis.recognizers.map(\.id) == [
            "reference-ll", "generated-slr", "earley-chart",
        ])
        #expect(analysis.recognizers.allSatisfy { $0.accepted })
    }

    @Test func retainsLanguageKitSessionAcrossVersionedEdits() async {
        let adapter = PL0WorkbenchAdapter()
        let original = "var x; begin x := 1 end."
        _ = await adapter.analyze(SourceSnapshot(version: 4, text: original))
        let location = (original as NSString).range(of: "1").location
        let edited = (original as NSString).replacingCharacters(
            in: NSRange(location: location, length: 1), with: "2")
        let analysis = await adapter.analyze(SourceSnapshot(
            version: 5,
            text: edited,
            edit: SourceEdit(baseVersion: 4,
                             replacedRange: SourceRange(location: location, length: 1),
                             replacementLength: 1)))

        #expect(analysis.parse.version == 5)
        #expect(analysis.parse.metrics.incrementalLexing.incremental)
        #expect(analysis.parse.metrics.incrementalParsing.incremental)
    }

    @Test func skipsRecognizersUntilRequestedForSameVersion() async {
        let adapter = PL0WorkbenchAdapter()
        let snapshot = SourceSnapshot(version: 10, text: "var x; begin x := 1 end.")

        let light = await adapter.analyze(snapshot, includeRecognizers: false)
        #expect(light.recognizers.isEmpty)

        let full = await adapter.analyze(snapshot, includeRecognizers: true)
        #expect(full.recognizers.map(\.id) == [
            "reference-ll", "generated-slr", "earley-chart",
        ])
        #expect(full.recognizers.allSatisfy { $0.accepted })
    }
}

extension PL0WorkbenchAdapterTests {
    /// Exercise the same comparison service as the inspector, using the kit's
    /// authoritative grammar and prepared token stream rather than test copies.
    @Test(arguments: [
        ".", "begin end.", "var x; begin x := 1 end.",
        "const n = 2; var x; begin x := n + 1 end.",
        "var x; begin x := 3; while x > 0 do x := x - 1 end.",
        "procedure p; begin end; call p.",
    ])
    func secondaryEnginesAcceptSimplePL0(source: String) async throws {
        let comparison = try await PL0WorkbenchAdapter().compare(SourceSnapshot(version: 1, text: source))
        for engine in [EcosystemParserEngine.earleySL, .earleyEL, .cyk] {
            let result = try #require(comparison.engines.first { $0.parser == engine })
            #expect(result.accepted, "\(engine): \(result.unsupportedReason ?? result.status); \(source)")
            #expect(result.productionIdentified)
            #expect((result.forestNodes ?? 0) > 0)
        }
    }

    @Test(arguments: ["", "begin end", "var ; .", "var x; begin x := end.", ".."])
    func secondaryEnginesRejectInvalidPL0(source: String) async throws {
        let comparison = try await PL0WorkbenchAdapter().compare(SourceSnapshot(version: 1, text: source))
        for engine in [EcosystemParserEngine.earleySL, .earleyEL, .cyk] {
            let result = try #require(comparison.engines.first { $0.parser == engine })
            #expect(!result.accepted, "\(engine) incorrectly accepted: \(source)")
        }
    }
}
