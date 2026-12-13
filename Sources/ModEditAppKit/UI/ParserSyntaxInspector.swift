import Parser
import SwiftUI

/// A forest-backed CST outline. Grammar/terminal structure and all coordinates
/// come from Parser; this view neither recognizes syntax nor chooses a parse.
@MainActor
struct ParserSyntaxInspector: View {
    @ObservedObject var model: EditorModel
    @State private var collapsed: Set<Int> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(model.format.displayName) CST").font(.headline)
            Text("Read-only • Native grammar structure").foregroundStyle(.secondary)
            if let view = model.syntaxInspection, view.revision.rawValue == model.textRevision {
                Text(status(view)).foregroundStyle(.secondary)
                if view.truncated { Text("Display limit reached; some branches are omitted.").foregroundStyle(.secondary) }
                tree(view)
                if !view.deletedRanges.isEmpty {
                    Text("Removed by recovery").foregroundStyle(.secondary)
                    ForEach(Array(view.deletedRanges.enumerated()), id: \.offset) { _, range in
                        Button {
                            model.revealSyntax(range, revision: view.revision)
                        } label: {
                            let p = model.lineAndColumn(at: range.location)
                            Text("\(p.line):\(p.column) — show original source")
                        }.buttonStyle(.plain)
                    }
                }
            } else {
                Text(model.syntaxInspectionFailure ?? "No syntax snapshot available. Completed fragments may appear when parsing can recognize them; see Problems for errors.")
                    .foregroundStyle(.secondary)
                Button("Refresh") { Task { await model.refreshLanguageDiagnostics() } }
            }
        }
        .font(.system(size: 12))
        .padding(10)
        .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: "\(model.format.id):\(model.textRevision)") { await model.refreshLanguageDiagnostics() }
        .onChange(of: model.syntaxInspection?.revision) { _ in collapsed = [] }
        .onChange(of: model.format.id) { _ in collapsed = [] }
    }

    private func status(_ view: ParseSyntaxInspection) -> String {
        switch view.coverage {
        case .complete: "Accepted source. Alternative parses are shown when the grammar is ambiguous."
        case .recovered: "Recovered parse: missing terminals are virtual; ranges refer to original source."
        case .partial: "Completed fragments only — this is not a complete accepted CST."
        }
    }

    private func label(_ row: ParseSyntaxInspection.Row) -> String {
        var result = row.label
        if let lexeme = row.lexeme {
            let preview = lexeme.prefix(49)
            result += "  " + String(reflecting: String(preview.prefix(48)))
            if preview.count > 48 { result += "…" }
        }
        if row.missing { result += " [missing]" }
        else if row.range.length == 0 { result += " [empty]" }
        return result
    }

    private func tree(_ view: ParseSyntaxInspection) -> some View {
        // Collapse using native preorder depths, not source containment (epsilon
        // and packed alternatives can share exactly the same source range).
        var hiddenBelow: Int?
        let visible = view.rows.filter { row in
            if let depth = hiddenBelow {
                if row.depth > depth { return false }
                hiddenBelow = nil
            }
            if collapsed.contains(row.id) { hiddenBelow = row.depth }
            return true
        }
        return GeometryReader { geometry in
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(visible) { row in
                        let branch = row.id + 1 < view.rows.count && view.rows[row.id + 1].depth > row.depth
                        HStack(spacing: 4) {
                            Button {
                                if !collapsed.insert(row.id).inserted { collapsed.remove(row.id) }
                            } label: {
                                Image(systemName: collapsed.contains(row.id) ? "chevron.right" : "chevron.down")
                                    .frame(width: 14)
                            }
                            .buttonStyle(.plain).disabled(!branch).opacity(branch ? 1 : 0)
                            Button {
                                model.revealSyntax(row.range, revision: view.revision)
                            } label: {
                                let p = model.lineAndColumn(at: row.range.location)
                                Text("\(p.line):\(p.column)  \(label(row))")
                                    .monospaced().fixedSize(horizontal: true, vertical: false)
                            }
                            .buttonStyle(.plain)
                            .help("Select this grammar element's original source range")
                        }
                        .padding(.leading, CGFloat(row.depth) * 12)
                    }
                }
                .frame(minWidth: geometry.size.width, alignment: .topLeading)
            }
        }
    }
}
