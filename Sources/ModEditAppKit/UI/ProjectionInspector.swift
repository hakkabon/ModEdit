import ModEditCore
import SwiftUI
import RenderedText
import IncrementalParsing

@MainActor
final class ProjectionInspection: ObservableObject {
    struct Snapshot {
        let projection: EditorProjection
        let format: String
        let revision: UInt64
        let parsedRange: Range<Int>
        let parsedBlocks: Int
    }
    @Published private(set) var snapshot: Snapshot?
    @Published private(set) var visibleSourceOffset = 0

    /// Publish scroll state only to projection consumers. Updating EditorModel
    /// itself would rebuild the preview/editor root on every scroll event.
    func updateVisibleSourceOffset(_ offset: Int) {
        if visibleSourceOffset != offset { visibleSourceOffset = offset }
    }

    func receive(_ projection: EditorProjection, format: String, revision: UInt64) {
        guard snapshot?.format != format || snapshot?.revision != revision else { return }
        let range: Range<Int>
        switch projection {
        case .markdown(let text): range = text.lastParsedRange
        case .latex(let parser, _, _): range = parser.lastParsedRange
        }
        snapshot = .init(projection: projection, format: format, revision: revision, parsedRange: range,
                         parsedBlocks: projection.document.blocks.count { $0.sourceRange.overlaps(range) })
    }

    func clear() {
        if snapshot != nil { snapshot = nil }
    }
}

@MainActor
struct ProjectionInspector: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var inspection: ProjectionInspection
    @State private var displayInput = ""

    @State private var showsOutline = true

    var body: some View {
        VStack(alignment: .leading) {
            if model.format.id == "latex" {
                Picker("LaTeX inspector", selection: $showsOutline) {
                    Text("Outline").tag(true)
                    Text("Projection & Recovery").tag(false)
                }
                .pickerStyle(.segmented)
                .padding([.horizontal, .top])
            }
            if model.format.id == "latex", showsOutline {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if let snapshot = inspection.snapshot, snapshot.format == "latex",
                           snapshot.revision == model.textRevision, model.canUseRenderedEditing,
                           case .latex(_, _, let sections) = snapshot.projection {
                            if sections.isEmpty { Text("No sections").foregroundStyle(.secondary) }
                            ForEach(sections) { section in
                                Button(section.title.isEmpty ? "Untitled section" : section.title) {
                                    model.revealLaTeXSection(section, revision: snapshot.revision)
                                }
                                .buttonStyle(.link)
                                .padding(.leading, CGFloat(section.level) * 14)
                                .accessibilityHint("Select heading in source")
                            }
                        } else {
                            Text(model.canUseRenderedEditing ? "Awaiting outline…" : "Outline unavailable at this document size.")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
            } else {
                projectionDetails
            }
        }
        .frame(minWidth: 245, idealWidth: 320)
    }

    private var projectionDetails: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 9) {
                Text("Projection & Recovery").font(.headline)
                if let snapshot = inspection.snapshot, snapshot.format == model.format.id,
                   snapshot.revision == model.textRevision, model.canUseRenderedEditing {
                    let projection = snapshot.projection
                    let document = projection.document
                    let parsed = snapshot.parsedRange
                    Text("Revision \(snapshot.revision) · UTF-16 offsets").foregroundStyle(.secondary)
                    Text("Source ↔ display").font(.subheadline.bold())
                    let caret = model.selection.location
                    if let display = document.map.displayOffset(for: caret) {
                        Text("Source \(caret) → display \(display)")
                    } else { Text("Source \(caret) · hidden markup") }
                    HStack {
                        TextField("Display offset (0…\(document.displayLength))", text: $displayInput)
                        if let offset = Int(displayInput), (0...document.displayLength).contains(offset) {
                            let source = document.map.sourceOffset(for: offset)
                            Button("Source \(source)") { reveal(source..<source) }
                        }
                    }
                    Divider()
                    Text("Recovery").font(.subheadline.bold())
                    if let analysis = model.languageAnalysis, analysis.revision.rawValue == snapshot.revision {
                        if analysis.recoveryEdits.isEmpty { Text("No active repairs") }
                        ForEach(Array(analysis.recoveryEdits.enumerated()), id: \.offset) { _, repair in
                            Button { reveal(repair.range.lowerBound..<repair.range.upperBound) } label: {
                                Text("\(description(repair.action)) at \(repair.range.location)")
                            }
                        }
                    } else { Text("Awaiting language analysis…") }
                    Divider()
                    Text("Parsed source \(parsed.lowerBound)..<\(parsed.upperBound)")
                    if case .latex(let parser, _, _) = projection {
                        Text("\(parser.reusedNodeCount) syntax nodes reused")
                    }
                    Text("\(snapshot.parsedBlocks) blocks parsed · \(document.blocks.count - snapshot.parsedBlocks) reused")
                    Text("Blocks").font(.subheadline.bold())
                    ForEach(document.blocks, id: \.id) { block in
                        let scanned = block.sourceRange.overlaps(parsed)
                        let reused = projection.lastReusedBlockIDs.contains(block.id)
                        Button { reveal(block.sourceRange) } label: {
                            Text("\(block.kind.rawValue)  \(block.sourceRange.lowerBound)..<\(block.sourceRange.upperBound) · \(scanned ? "Parsed" : "Reused")\(scanned && reused ? ", projection retained" : "")")
                        }
                    }
                } else {
                    Text(model.canUseRenderedEditing ? "Awaiting projection…" : "Projection unavailable at this document size.")
                }
            }
            .padding()
        }
        .buttonStyle(.link)
        .frame(minWidth: 245, idealWidth: 320)
    }

    private func reveal(_ range: Range<Int>) {
        model.revealSourceRange(.init(location: range.lowerBound, length: range.count))
    }

    private func description(_ action: LanguageProviderRecoveryAction) -> String {
        switch action {
        case .insert(let terminal, _): "Insert \(terminal)"
        case .delete(let terminal, _): "Delete \(terminal)"
        case .replace(let terminal, _, let replacement): "Replace \(terminal) with \(replacement)"
        case .skip(let terminals, _): "Skip \(terminals.joined(separator: " "))"
        }
    }
}
