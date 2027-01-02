import ModEditCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let dotSource = UTType(exportedAs: "io.github.hakkabon.dot-source", conformingTo: .plainText)
    static let pascalSource = UTType(importedAs: "io.github.hakkabon.pascal-source", conformingTo: .plainText)
    static let markdownSource = UTType(importedAs: "net.daringfireball.markdown", conformingTo: .plainText)
}

enum PadFormat: String, Sendable {
    case dot, markdown, pascal
    var initialText: String {
        switch self {
        case .dot: "digraph {\n    start -> finish\n}\n"
        case .markdown: "# New document\n\nStart writing here.\n"
        case .pascal: "program Demo;\nbegin\nend."
        }
    }
    static func forURL(_ url: URL) -> Self {
        switch url.pathExtension.lowercased() {
        case "md", "markdown", "mdown": .markdown
        case "pas", "p": .pascal
        default: .dot
        }
    }
}

@main
struct ModEditPadApp: App {
    init() {
        _ = try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                         appropriateFor: nil, create: true)
        #if DEBUG
        // UI tests can seed exact source bytes without the keyboard altering
        // punctuation. The file still opens through the native browser.
        let environment = ProcessInfo.processInfo.environment
        if let name = environment["MODEDIT_UI_TEST_PASCAL_FILE"],
           let prefix = ["DataTypesDemo-", "ControlFlowDemo-", "SubroutinesDemo-", "FixedArrayDemo-"].first(where: { name.hasPrefix($0) }),
           name.hasSuffix(".pas"),
           UUID(uuidString: String(name.dropFirst(prefix.count).dropLast(4))) != nil,
           let source = environment["MODEDIT_UI_TEST_PASCAL_SOURCE"] {
            try? Data(source.utf8).write(to: URL.documentsDirectory.appending(path: name), options: .atomic)
        }
        #endif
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
