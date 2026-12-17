import ModEditCore
import DOTRendering
import SwiftUI
import UniformTypeIdentifiers

/// The two files the iPad prototype can export.
enum PadExportFormat: String, CaseIterable, Identifiable {
    case html
    case pdf

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .html: return "HTML"
        case .pdf: return "PDF"
        }
    }

    var fileExtension: String { rawValue }

    var contentType: UTType {
        switch self {
        case .html: return .html
        case .pdf: return .pdf
        }
    }
}

/// A generated export payload. `fileExporter` only needs to write bytes; the
/// source document type stays separate.
struct PadExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.html, .pdf] }
    static var writableContentTypes: [UTType] { [.html, .pdf] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Builds export payloads for the iPad document browser.
///
/// HTML uses the same shared SVG body and editor page shell as the macOS DOT export. PDF uses the
/// shared Core Graphics renderer because the prototype has no preview web
/// view; both read the already-laid-out `DOTDrawing`.
@MainActor
final class PadExporter: ObservableObject {
    @Published var isPresented = false
    @Published var document: PadExportDocument?
    @Published var contentType: UTType = .html
    @Published var filename = "graph.html"
    @Published var errorMessage: String?

    func export(_ format: PadExportFormat,
                drawing: DOTDrawing,
                documentName: String) {
        contentType = format.contentType
        filename = Self.filename(for: documentName, format: format)
        errorMessage = nil

        switch format {
        case .html:
            document = PadExportDocument(
                data: Data(PreviewPage.wrap(body: drawing.svgBody()).utf8))
            isPresented = true
        case .pdf:
            Task {
                do {
                    let data = try await Task.detached(priority: .userInitiated) {
                        try drawing.pdfData(creator: "ModEdit", title: "ModEdit DOT export")
                    }.value
                    document = PadExportDocument(data: data)
                    isPresented = true
                } catch {
                    document = nil
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    static func filename(for documentName: String,
                         format: PadExportFormat) -> String {
        let base = (documentName as NSString).deletingPathExtension
        let stem = base.isEmpty || base == "." ? "Untitled" : base
        return "\(stem).\(format.fileExtension)"
    }
}
