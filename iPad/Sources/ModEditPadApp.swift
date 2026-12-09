import ModEditCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let dotSource = UTType(exportedAs: "io.github.hakkabon.dot-source", conformingTo: .plainText)
}

struct DOTDocument: FileDocument {
    static var readableContentTypes: [UTType] {
        // Existing .dot files can have a different registered UTI on a user's
        // device. Validate UTF-8 on opening, regardless of that association.
        [.dotSource, .data]
    }
    static var writableContentTypes: [UTType] { [.dotSource] }
    private var storage = UTF16TextBuffer("digraph {\n    start -> finish\n}\n")
    private var encoding = String.Encoding.utf8
    private var byteOrderMark: TextIO.ByteOrderMark?
    var text: String {
        get { storage.string() }
        set {
            let old = storage.string()
            guard let diff = SourceDiff.between(old, newValue) else { return }
            let replacement = (newValue as NSString).substring(with: NSRange(location: diff.range.lowerBound, length: diff.replacementLength))
            storage.replace(in: NSRange(diff.range), with: replacement)
        }
    }

    init() {}

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        let decoded = try TextIO.decode(data)
        storage = UTF16TextBuffer(decoded.text)
        encoding = decoded.encoding
        byteOrderMark = decoded.byteOrderMark
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: try TextIO.encode(text, as: encoding, byteOrderMark: byteOrderMark))
    }
}

@main
struct ModEditPadApp: App {
    init() {
        // Files exposes the app's local location once its Documents directory
        // exists, including on a newly installed simulator.
        _ = try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                         appropriateFor: nil, create: true)
    }

    var body: some Scene {
        DocumentGroup(newDocument: DOTDocument()) { configuration in
            PadEditor(document: configuration.$document,
                      documentName: configuration.fileURL?.lastPathComponent
                        ?? "Untitled.dot")
                .navigationTitle(configuration.fileURL?.lastPathComponent ?? "Untitled.dot")
        }
    }
}
