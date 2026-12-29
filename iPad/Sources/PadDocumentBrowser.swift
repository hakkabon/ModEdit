import ModEditCore
import SwiftUI
import UIKit

/// UIDocument owns file coordination/autosaving; the existing shared core owns
/// the synchronized text, encoding and immutable save snapshot. Background saves
/// never read a SwiftUI binding or pair text with another revision's encoding.
final class PadFileDocument: UIDocument, @unchecked Sendable {
    nonisolated let store: EditorTextDocument<PadFormat, [PadFormat]>
    override init(fileURL url: URL) {
        store = .init(registry: [.dot, .markdown, .pascal], format: .forURL(url))
        super.init(fileURL: url)
    }
    nonisolated override func load(fromContents contents: Any, ofType typeName: String?) throws {
        guard let data = contents as? Data else { throw CocoaError(.fileReadCorruptFile) }
        store.load(try TextIO.decode(data), format: store.content.format)
    }
    nonisolated override func contents(forType typeName: String) throws -> Any {
        let snapshot = store.snapshot()
        return try TextIO.encode(snapshot.text, as: snapshot.encoding, byteOrderMark: snapshot.byteOrderMark)
    }
}

@MainActor
private final class PadOpenDocument: ObservableObject {
    struct Content { let text: String; let generation: UInt64 }
    @Published private(set) var content: Content
    var text: String { content.text }
    let file: PadFileDocument
    init(_ file: PadFileDocument) {
        self.file = file
        let snapshot = file.store.snapshot()
        content = .init(text: snapshot.text, generation: snapshot.generation)
        file.store.setExternalChangeObserver { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refresh()
            }
        }
    }
    private func refresh() {
        let snapshot = file.store.snapshot()
        content = .init(text: snapshot.text, generation: snapshot.generation)
    }
    func edit(_ source: String) {
        guard let change = SourceDiff.between(text, source) else { return }
        let replacement = (source as NSString).substring(with: NSRange(location: change.range.lowerBound, length: change.replacementLength))
        guard let generation = file.store.replaceText(in: NSRange(change.range), with: replacement,
                                                       ifGeneration: content.generation) else {
            refresh()
            return
        }
        content = .init(text: source, generation: generation)
        file.updateChangeCount(.done)
    }
}

private struct PadDocumentScreen: View {
    @StateObject private var model: PadOpenDocument
    let close: () -> Void
    init(file: PadFileDocument, close: @escaping () -> Void) {
        _model = StateObject(wrappedValue: PadOpenDocument(file))
        self.close = close
    }
    var body: some View {
        NavigationStack {
            PadEditor(text: Binding(get: { model.text }, set: { model.edit($0) }),
                      format: model.file.store.content.format,
                      snapshot: .init(text: model.content.text, revision: .init(model.content.generation)),
                      currentGeneration: { model.file.store.textGeneration },
                      diagnosticExcerpt: { range, generation in
                          model.file.store.diagnosticExcerpt(in: range, ifGeneration: generation)
                      },
                      documentName: model.file.fileURL.lastPathComponent)
                .navigationTitle(model.file.fileURL.lastPathComponent)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Documents", action: close).accessibilityIdentifier("CloseDocument") } }
        }
    }
}

/// A native browser with an explicit creation choice. SwiftUI DocumentGroup's
/// iPad creation action only picked the first registered scene, so it could
/// silently create Markdown when the user wanted a graph.
struct PadDocumentBrowser: UIViewControllerRepresentable {
    let incoming: PadOpenRequest?
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIViewController(context: Context) -> UIDocumentBrowserViewController {
        let browser = UIDocumentBrowserViewController(forOpening: [.markdownSource, .dotSource, .pascalSource, .data])
        browser.allowsDocumentCreation = true
        browser.allowsPickingMultipleItems = false
        browser.delegate = context.coordinator
        context.coordinator.browser = browser
        return browser
    }
    func updateUIViewController(_ browser: UIDocumentBrowserViewController, context: Context) {
        if let incoming, incoming.id != context.coordinator.incomingID {
            context.coordinator.incomingID = incoming.id
            context.coordinator.open(incoming.url)
        }
    }

    @MainActor
    // UIKit invokes these delegate callbacks on the main thread. Older SDK
    // annotations omit that guarantee from the delegate protocol itself.
    final class Coordinator: NSObject, @preconcurrency UIDocumentBrowserViewControllerDelegate {
        weak var browser: UIDocumentBrowserViewController?
        private weak var editor: UIViewController?
        private var file: PadFileDocument?
        private var accessedURL: URL?
        var incomingID: UUID?

        func documentBrowser(_ controller: UIDocumentBrowserViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { open(url) }
        }
        func documentBrowser(_ controller: UIDocumentBrowserViewController,
                             didImportDocumentAt sourceURL: URL, toDestinationURL destinationURL: URL) {
            open(destinationURL)
        }
        func documentBrowser(_ controller: UIDocumentBrowserViewController,
                             didRequestDocumentCreationWithHandler handler: @escaping (URL?, UIDocumentBrowserViewController.ImportMode) -> Void) {
            let sheet = UIAlertController(title: "New document", message: nil, preferredStyle: .actionSheet)
            for (name, format, ext) in [("Markdown document", PadFormat.markdown, "md"), ("DOT graph", .dot, "dot"),
                                        ("Pascal source", .pascal, "pas")] {
                sheet.addAction(UIAlertAction(title: name, style: .default) { _ in
                    do {
                        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                        let url = directory.appendingPathComponent("Untitled.\(ext)")
                        try Data(format.initialText.utf8).write(to: url, options: .atomic)
                        handler(url, .move)
                    } catch {
                        handler(nil, .none)
                        self.showError(error.localizedDescription)
                    }
                })
            }
            sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in handler(nil, .none) })
            sheet.popoverPresentationController?.sourceView = controller.view
            sheet.popoverPresentationController?.sourceRect = CGRect(x: controller.view.bounds.maxX - 32, y: 75, width: 1, height: 1)
            controller.present(sheet, animated: true)
        }
        func open(_ url: URL) {
            if let file { close(file, next: url); return }
            let document = PadFileDocument(fileURL: url)
            file = document
            if url.startAccessingSecurityScopedResource() { accessedURL = url }
            document.open { success in
                Task { @MainActor in
                    guard success else {
                        self.file = nil
                        self.releaseAccess()
                        self.showError("Could not open this text document.")
                        return
                    }
                    let screen = UIHostingController(rootView: PadDocumentScreen(file: document) { [weak self] in self?.close(document) })
                    screen.modalPresentationStyle = .fullScreen
                    self.editor = screen
                    self.browser?.present(screen, animated: true)
                }
            }
        }
        private func close(_ document: PadFileDocument, next: URL? = nil) {
            editor?.view.endEditing(true)
            document.close { success in
                Task { @MainActor in
                    guard success else { self.showError("The document could not be saved. It remains open."); return }
                    self.file = nil
                    self.releaseAccess()
                    self.editor?.dismiss(animated: true) {
                        if let next { self.open(next) }
                    }
                }
            }
        }
        private func releaseAccess() {
            accessedURL?.stopAccessingSecurityScopedResource()
            accessedURL = nil
        }
        private func showError(_ message: String) {
            let alert = UIAlertController(title: "Document", message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            (editor ?? browser)?.present(alert, animated: true)
        }
    }
}
