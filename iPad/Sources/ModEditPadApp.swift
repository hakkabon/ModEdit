import ModEditCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let dotSource = UTType(exportedAs: "io.github.hakkabon.dot-source", conformingTo: .plainText)
    static let markdownSource = UTType(importedAs: "net.daringfireball.markdown", conformingTo: .plainText)
}

enum PadFormat: String, Sendable {
    case dot, markdown
    var initialText: String {
        self == .dot ? "digraph {\n    start -> finish\n}\n" : "# New document\n\nStart writing here.\n"
    }
    static func forURL(_ url: URL) -> Self {
        ["md", "markdown", "mdown"].contains(url.pathExtension.lowercased()) ? .markdown : .dot
    }
}

@main
struct ModEditPadApp: App {
    init() {
        _ = try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                         appropriateFor: nil, create: true)
    }
    var body: some Scene { WindowGroup { PadBrowserScene() } }
}

struct PadOpenRequest: Identifiable {
    let id = UUID()
    let url: URL
}

/// File-opening requests belong to one scene, not to the process-wide App.
/// An ID also allows the same URL to be opened again after closing it.
private struct PadBrowserScene: View {
    @State private var incoming: PadOpenRequest?
    var body: some View {
        PadDocumentBrowser(incoming: incoming).ignoresSafeArea()
            .onOpenURL { incoming = PadOpenRequest(url: $0) }
    }
}
