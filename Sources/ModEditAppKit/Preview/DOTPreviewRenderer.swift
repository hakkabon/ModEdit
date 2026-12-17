import ModEditCore
import DOTLanguage
import DOTRendering
import Foundation
import IncrementalParsing

/// DOT has no HTML preview in the live pane, but export projects the same
/// native layout as SVG so the existing HTML and PDF export pipeline can write
/// it.
struct DOTPreviewRenderer: PreviewRenderer {
    /// The native DOT pane refuses larger sources, so export uses the same
    /// limit rather than producing a graph the pane never showed.
    static let maximumSourceLength = DOTPreviewLimits.maximumSourceLength

    func renderHTML(from source: String) async throws -> String {
        try await renderHTML(from: source, baseURL: nil)
    }

    func renderHTML(from source: String, baseURL: URL?) async throws -> String {
        guard source.utf16.count <= Self.maximumSourceLength else {
            throw DOTPreviewExportError.tooLarge
        }
        let session = DOTProviderSession()
        let preview = try await session.analyzeGraph(
            .init(text: source, revision: .init(0)))
        switch preview {
        case .graph(let graph):
            let drawing = try await DOTLayout(maximumNodes: DOTPreviewLimits.maximumNodes, maximumEdges: DOTPreviewLimits.maximumEdges).draw(graph)
            return PreviewPage.wrap(body: drawing.svgBody())
        case .invalid:
            throw DOTPreviewExportError.invalid
        case .unsupported(let message):
            throw DOTPreviewExportError.unsupported(message)
        }
    }
}

enum DOTPreviewExportError: LocalizedError {
    case invalid
    case unsupported(String)
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .invalid:
            return "Fix the DOT errors before exporting the graph."
        case .unsupported(let message):
            return message
        case .tooLarge:
            return "DOT export is limited to 65,536 UTF-16 units."
        }
    }
}
