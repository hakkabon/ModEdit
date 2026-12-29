import IncrementalParsing
import LanguageTooling
import Parser
import SwiftUI

struct PadSyntaxPresentation: Identifiable {
    let id = UUID()
    let revision: UInt64
    let inspection: ParseSyntaxInspection?
    let lineMap: SourceLineMap

    init(snapshot: SourceSnapshot, inspection: ParseSyntaxInspection?) {
        revision = snapshot.revision.rawValue
        lineMap = SourceLineMap(snapshot.text)
        self.inspection = inspection
    }
}

/// Renders parser-owned rows in preorder. Collapsing is presentation state; it
/// does not alter the syntax snapshot or the ranges used to navigate the source.
struct PadSyntaxInspector: View {
    let presentation: PadSyntaxPresentation
    let reveal: (SourceRange) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var collapsed: Set<Int> = []

    var body: some View {
        NavigationStack {
            Group {
                if let inspection = presentation.inspection, !inspection.rows.isEmpty {
                    tree(inspection)
                } else {
                    ContentUnavailableView("No syntax tree available", systemImage: "point.3.connected.trianglepath.dotted")
                }
            }
            .navigationTitle("Pascal CST")
            .toolbar { Button("Done") { dismiss() } }
        }
    }

    private func tree(_ inspection: ParseSyntaxInspection) -> some View {
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text(coverageDescription(inspection))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 8)
                if inspection.truncated {
                    Text("Some branches are omitted because the display limit was reached.")
                        .foregroundStyle(.secondary)
                }
                ForEach(visibleRows(inspection)) { row in
                    let hasChildren = row.id + 1 < inspection.rows.count && inspection.rows[row.id + 1].depth > row.depth
                    HStack(spacing: 4) {
                        if hasChildren {
                            Button {
                                if !collapsed.insert(row.id).inserted { collapsed.remove(row.id) }
                            } label: {
                                Image(systemName: collapsed.contains(row.id) ? "chevron.right" : "chevron.down")
                                    .frame(width: 32, height: 34)
                            }
                            .accessibilityLabel(collapsed.contains(row.id) ? "Expand \(row.label)" : "Collapse \(row.label)")
                            .accessibilityIdentifier("PascalCSTBranch-\(row.label)-\(location(row.range))")
                        } else {
                            Spacer().frame(width: 32)
                        }
                        Button {
                            reveal(row.range)
                        } label: {
                            Text("\(location(row.range))  \(label(row))")
                                .font(.system(.callout, design: .monospaced))
                                .fixedSize(horizontal: true, vertical: false)
                                .frame(minHeight: 34, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("PascalCSTNode-\(row.label)-\(location(row.range))")
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, CGFloat(min(row.depth, 32)) * 12)
                }
                if !inspection.deletedRanges.isEmpty {
                    Text("Removed by recovery").foregroundStyle(.secondary).padding(.top, 8)
                    ForEach(inspection.deletedRanges, id: \.self) { range in
                        Button("Show original source at \(location(range))") { reveal(range) }
                    }
                }
            }
            .padding()
        }
        .defaultScrollAnchor(.topLeading)
    }

    private func visibleRows(_ inspection: ParseSyntaxInspection) -> [ParseSyntaxInspection.Row] {
        var hiddenBelow: Int?
        return inspection.rows.filter { row in
            if let depth = hiddenBelow, row.depth > depth { return false }
            hiddenBelow = collapsed.contains(row.id) ? row.depth : nil
            return true
        }
    }

    private func location(_ range: SourceRange) -> String {
        let position = presentation.lineMap.position(of: range.location)
        return "\(position.line + 1):\(position.character + 1)"
    }

    private func coverageDescription(_ inspection: ParseSyntaxInspection) -> String {
        switch inspection.coverage {
        case .complete: "Accepted syntax"
        case .recovered: "Recovered syntax. Missing terminals are virtual."
        case .partial: "Partial syntax. Only recognized fragments are shown."
        }
    }

    private func label(_ row: ParseSyntaxInspection.Row) -> String {
        let lexeme = row.lexeme.map { "  " + String(reflecting: String($0.prefix(48))) } ?? ""
        let marker = row.missing ? " [missing]" : row.range.isEmpty ? " [empty]" : ""
        return row.label + lexeme + marker
    }
}
