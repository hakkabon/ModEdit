import ModEditCore
import DOTLanguage
import IncrementalParsing
import DOTRendering
import SwiftLayoutRendering
import SwiftUI

struct DOTPreviewDisplay {
    private(set) var revision: UInt64?
    private(set) var drawing: DOTDrawing?
    private(set) var message: String?

    mutating func show(_ drawing: DOTDrawing, revision: UInt64) {
        self.drawing = drawing
        self.revision = revision
        message = drawing.scene.nodes.isEmpty ? "This graph has no nodes." : nil
    }

    mutating func report(_ message: String) {
        self.message = drawing?.scene.nodes.isEmpty == false
            ? "Showing the previous graph. \(message)" : message
    }

    func canReveal(at currentRevision: UInt64) -> Bool {
        revision == currentRevision
    }
}

@MainActor
struct DOTPreviewPane: View {
    @ObservedObject var model: EditorModel
    @State private var session = DOTProviderSession()
    @State private var layout = DOTLayout(maximumNodes: DOTPreviewLimits.maximumNodes, maximumEdges: DOTPreviewLimits.maximumEdges)
    @State private var display = DOTPreviewDisplay()

    var body: some View {
        VStack(spacing: 0) {
            if let message = display.message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            if let drawing = display.drawing, !drawing.scene.nodes.isEmpty {
                graph(drawing)
            } else if display.message == nil {
                ProgressView("Laying out graph…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Spacer()
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .task(id: model.textRevision) {
            let revision = model.textRevision
            await refresh(revision: revision)
        }
    }

    private func refresh(revision: UInt64) async {
        do {
            try await Task.sleep(for: .milliseconds(250))
            guard isCurrent(revision) else { return }
            guard let text = model.previewSnapshot(upTo: DOTPreviewLimits.maximumSourceLength) else {
                display.report("DOT preview is limited to 65,536 UTF-16 units.")
                return
            }
            let preview = try await session.analyzeGraph(.init(text: text, revision: .init(revision)))
            guard isCurrent(revision) else { return }
            switch preview {
            case .graph(let graph):
                let drawing = try await layout.draw(graph)
                guard isCurrent(revision) else { return }
                display.show(drawing, revision: revision)
            case .invalid:
                display.report("Check Problems for the current DOT errors.")
            case .unsupported(let message):
                display.report(message)
            }
        } catch {
            if isCurrent(revision) { display.report(error.localizedDescription) }
        }
    }

    private func isCurrent(_ revision: UInt64) -> Bool {
        !Task.isCancelled && model.format is DOTFormat && model.textRevision == revision
            && model.documentTextGeneration == revision
    }

    private func graph(_ drawing: DOTDrawing) -> some View {
        GeometryReader { viewport in
            let width = max(viewport.size.width, drawing.scene.bounds.width + 48)
            let height = max(viewport.size.height, drawing.scene.bounds.height + 48)
            let offset = CGPoint(x: width / 2 - drawing.scene.bounds.midX,
                                 y: height / 2 - drawing.scene.bounds.midY)
            ScrollView([.horizontal, .vertical]) {
                GraphDrawingView(drawing.scene, offset: offset) { node in
                    if let source = drawing.sources[node.id] {
                        Button {
                            guard display.canReveal(at: model.documentTextGeneration),
                                  model.format is DOTFormat else { return }
                            model.revealSourceRange(source.range)
                        } label: {
                            Text(node.label)
                                .font(.system(size: 13))
                                .lineLimit(3)
                                .padding(.horizontal, 8)
                                .frame(width: node.size.width, height: node.size.height)
                                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor.opacity(0.55)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!display.canReveal(at: model.textRevision))
                        .accessibilityLabel(source.label.isEmpty ? source.id : source.label)
                        .help("Reveal \(source.id) in source")
                    }
                }
                .frame(width: width, height: height)
            }
        }
    }

}
