import Foundation
import Testing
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
    }

    @Test func releaseMatrixMatchesInstalledProviders() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let snapshot = try JSONDecoder().decode(Snapshot.self,
            from: Data(contentsOf: root.appendingPathComponent("Release/EditorCapabilities.json")))
        #expect(snapshot.schemaVersion == 1)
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
        }
    }
}
