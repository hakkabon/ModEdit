import IncrementalParsing
import LanguageTooling
import Parser
import SwiftUI

struct PadSyntaxPresentation {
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
    let presentation: PadSyntaxPresentation?
    let selection: NSRange
    let close: () -> Void
    let reveal: (SourceRange) -> Void
    @State private var collapsed: Set<Int> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Pascal CST").font(.headline)
                Spacer()
                Button("Close Syntax Tree", systemImage: "xmark") { close() }
                    .labelStyle(.iconOnly)
            }
            .padding(8)
            Divider()
            if let presentation {
                if let inspection = presentation.inspection, !inspection.rows.isEmpty {
                    tree(inspection, map: presentation.lineMap)
                } else {
                    ContentUnavailableView("No syntax tree available", systemImage: "point.3.connected.trianglepath.dotted")
                }
            } else {
                ProgressView("Updating syntax tree…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: presentation?.revision) { _, _ in collapsed = [] }
    }

    private func tree(_ inspection: ParseSyntaxInspection, map: SourceLineMap) -> some View {
        let (rows, selectedID) = visibleRows(inspection, matching: matchingRow(in: inspection)?.id)
        return ScrollViewReader { proxy in
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Text(coverageDescription(inspection))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 8)
                    if inspection.truncated {
                        Text("Some branches are omitted because the display limit was reached.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(rows) { row in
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
                                .accessibilityIdentifier("PascalCSTBranch-\(row.label)-\(location(row.range, map: map))")
                            } else {
                                Spacer().frame(width: 32)
                            }
                            Button {
                                reveal(row.range)
                            } label: {
                                Text("\(location(row.range, map: map))  \(label(row))")
                                    .font(.system(.callout, design: .monospaced))
                                    .fixedSize(horizontal: true, vertical: false)
                                    .frame(minHeight: 34, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityIdentifier("PascalCSTNode-\(row.label)-\(location(row.range, map: map))")
                            .accessibilityAddTraits(selectedID == row.id ? .isSelected : [])
                            .accessibilityValue(selectedID == row.id ? "Current source selection" : "")
                        }
                        .buttonStyle(.plain)
                        .padding(.leading, CGFloat(min(row.depth, 32)) * 12)
                        .background(selectedID == row.id ? Color.accentColor.opacity(0.22) : .clear)
                        .id(row.id)
                    }
                    if !inspection.deletedRanges.isEmpty {
                        Text("Removed by recovery").foregroundStyle(.secondary).padding(.top, 8)
                        ForEach(inspection.deletedRanges, id: \.self) { range in
                            Button("Show original source at \(location(range, map: map))") { reveal(range) }
                        }
                    }
                }
                .padding()
            }
            .accessibilityIdentifier("PascalCSTList")
            .defaultScrollAnchor(.topLeading)
            .onChange(of: selectedID, initial: true) { _, id in
                if let id { proxy.scrollTo(id, anchor: .topLeading) }
            }
        }
    }

    private func matchingRow(in inspection: ParseSyntaxInspection) -> ParseSyntaxInspection.Row? {
        inspection.rows.filter { row in
            guard (row.kind == .rule || row.kind == .terminal), !row.missing, !row.range.isEmpty,
                  row.range.location <= selection.location else { return false }
            return selection.length == 0
                ? selection.location <= row.range.upperBound
                : NSMaxRange(selection) <= row.range.upperBound
        }.min { first, second in
            func rank(_ row: ParseSyntaxInspection.Row) -> (Int, Int, Int, Int) {
                (row.range.upperBound == selection.location ? 1 : 0,
                 row.range.length, row.kind == .terminal ? 0 : 1, -row.depth)
            }
            return rank(first) < rank(second)
        }
    }

    private func visibleRows(_ inspection: ParseSyntaxInspection, matching: Int?)
        -> ([ParseSyntaxInspection.Row], Int?) {
        var hiddenBy: ParseSyntaxInspection.Row?
        var selected = matching
        let rows = inspection.rows.filter { row in
            if let ancestor = hiddenBy, row.depth > ancestor.depth {
                if row.id == matching { selected = ancestor.id }
                return false
            }
            hiddenBy = collapsed.contains(row.id) ? row : nil
            return true
        }
        return (rows, selected)
    }

    private func location(_ range: SourceRange, map: SourceLineMap) -> String {
        let position = map.position(of: range.location)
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
