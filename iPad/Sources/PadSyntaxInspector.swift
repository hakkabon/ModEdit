import IncrementalParsing
import LanguageTooling
import Parser
import SwiftUI

struct PadSyntaxPresentation {
    struct RecoveryToken: Hashable {
        enum Kind: String { case missing = "Missing", skipped = "Skipped" }
        let kind: Kind
        let range: SourceRange
        let spelling: String
    }

    enum StreamRow: Hashable {
        case authored(Int)
        case recovery(Int)
    }

    let revision: UInt64
    let inspection: ParseSyntaxInspection?
    let lineMap: SourceLineMap
    let source: NSString
    let tokens: [LanguageProviderToken]
    let recovery: [RecoveryToken]
    let stream: [StreamRow]

    init(snapshot: SourceSnapshot, inspection: ParseSyntaxInspection?, analysis: LanguageProviderAnalysis?) {
        revision = snapshot.revision.rawValue
        lineMap = SourceLineMap(snapshot.text)
        self.inspection = inspection
        source = snapshot.text as NSString
        // The provider supplies the lexical ranges and classifications. Retain
        // only nonempty ranges that can be revealed in this source revision.
        let providerTokens = (analysis?.tokens ?? []).filter { !$0.range.isEmpty && $0.range.upperBound <= snapshot.utf16Count }
            .sorted { $0.range.location < $1.range.location }
        var markers: [RecoveryToken] = (analysis?.recoveryEdits ?? []).compactMap { edit in
            let range = edit.action.range
            guard range.upperBound <= snapshot.utf16Count else { return nil }
            switch edit.action {
            case .insert(let spelling, _):
                return .init(kind: .missing, range: range, spelling: spelling)
            case .replace(_, _, let spelling) where range.isEmpty:
                return .init(kind: .missing, range: range,
                             spelling: spelling.trimmingCharacters(in: .whitespacesAndNewlines))
            case .delete where !range.isEmpty, .skip where !range.isEmpty:
                return .init(kind: .skipped, range: range, spelling: "")
            default:
                return nil
            }
        }
        // A native recovery can expose source-map events even when the kit
        // cannot offer a concrete text edit for the missing terminal.
        let editedRanges = Set(markers.map(\.range))
        for row in inspection?.rows ?? [] where row.missing && row.range.isEmpty &&
            row.range.upperBound <= snapshot.utf16Count && !editedRanges.contains(row.range) {
            markers.append(.init(kind: .missing, range: row.range, spelling: row.label))
        }
        for range in inspection?.deletedRanges ?? [] where !range.isEmpty &&
            range.upperBound <= snapshot.utf16Count && !editedRanges.contains(range) {
            markers.append(.init(kind: .skipped, range: range, spelling: ""))
        }
        var seen: Set<RecoveryToken> = []
        let recoveryTokens = markers.filter { seen.insert($0).inserted }.sorted {
            ($0.range.location, $0.range.length) < ($1.range.location, $1.range.length)
        }
        let skipped = Set(recoveryTokens.filter { $0.kind == .skipped }.map(\.range))
        let authored = providerTokens.indices.filter { !skipped.contains(providerTokens[$0].range) }
            .map { (providerTokens[$0].range.location, 1, StreamRow.authored($0)) }
        let virtual = recoveryTokens.indices.map { (recoveryTokens[$0].range.location, 0, StreamRow.recovery($0)) }
        tokens = providerTokens
        recovery = recoveryTokens
        stream = (authored + virtual).sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map { $0.2 }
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
            if let presentation {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        paneTitle("Pascal CST")
                        Divider()
                        if presentation.inspection?.rows.isEmpty == false || !presentation.recovery.isEmpty {
                            tree(presentation)
                        } else {
                            ContentUnavailableView("No syntax tree available", systemImage: "point.3.connected.trianglepath.dotted")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                    Divider()

                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            paneTitle("Token Stream")
                            Spacer(minLength: 0)
                            Button("Close Syntax Tree", systemImage: "xmark") { close() }
                                .labelStyle(.iconOnly)
                                .padding(.trailing, 8)
                        }
                        Divider()
                        tokenStream(presentation)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                HStack {
                    paneTitle("Pascal CST")
                    Spacer()
                    Button("Close Syntax Tree", systemImage: "xmark") { close() }
                        .labelStyle(.iconOnly)
                        .padding(.trailing, 8)
                }
                ProgressView("Updating syntax tree…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: presentation?.revision) { _, _ in collapsed = [] }
    }

    private func paneTitle(_ title: String) -> some View {
        Text(title).font(.headline).lineLimit(1).padding(8)
    }

    @ViewBuilder
    private func tokenStream(_ presentation: PadSyntaxPresentation) -> some View {
        let selected = selectedTokens(in: presentation.tokens)
        let activeRecovery = presentation.recovery.indices.first { isSelected(presentation.recovery[$0].range) }
        let anchor = activeRecovery.map(PadSyntaxPresentation.StreamRow.recovery)
            ?? selected.first.map(PadSyntaxPresentation.StreamRow.authored)
        if presentation.stream.isEmpty {
            ContentUnavailableView("No tokens", systemImage: "text.line.first.and.arrowtriangle.forward")
        } else {
            ScrollViewReader { proxy in
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(presentation.stream, id: \.self) { row in
                            switch row {
                            case .authored(let index):
                                let token = presentation.tokens[index]
                                let position = location(token.range, map: presentation.lineMap)
                                tokenRow("\(position)  \(token.classification)  \(sourcePreview(token.range, in: presentation))",
                                         range: token.range, identifier: "PascalToken-\(position)",
                                         highlighted: selected.contains(index))
                            case .recovery(let index):
                                let marker = presentation.recovery[index]
                                recoveryRow(marker, in: presentation, prefix: "PascalToken")
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                .accessibilityIdentifier("PascalTokenList")
                .onChange(of: anchor, initial: true) { _, row in
                    if let row { proxy.scrollTo(row, anchor: .topLeading) }
                }
            }
        }
    }

    private func tokenRow(_ text: String, range: SourceRange, identifier: String,
                          highlighted: Bool, isRecovery: Bool = false) -> some View {
        Button {
            reveal(range)
        } label: {
            Text(text)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(isRecovery ? Color.orange : Color.primary)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minHeight: 34, alignment: .leading)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(highlighted ? Color.accentColor.opacity(0.22) : .clear)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(highlighted ? .isSelected : [])
        .accessibilityValue(highlighted ? "Current source selection" : "")
    }

    private func recoveryRow(_ marker: PadSyntaxPresentation.RecoveryToken,
                             in presentation: PadSyntaxPresentation, prefix: String) -> some View {
        let position = location(marker.range, map: presentation.lineMap)
        let spelling = marker.kind == .missing ? marker.spelling : sourcePreview(marker.range, in: presentation)
        return tokenRow("\(position)  \(marker.kind.rawValue)  \(spelling)", range: marker.range,
                        identifier: "\(prefix)-\(marker.kind.rawValue)-\(position)",
                        highlighted: isSelected(marker.range), isRecovery: true)
    }

    private func sourcePreview(_ range: SourceRange, in presentation: PadSyntaxPresentation) -> String {
        let prefix = presentation.source.substring(with: NSRange(location: range.location, length: min(range.length, 96)))
        let lexeme = String(reflecting: String(prefix.prefix(48)))
        return lexeme + (range.length > prefix.utf16.count || prefix.count > 48 ? "…" : "")
    }

    private func isSelected(_ range: SourceRange) -> Bool {
        if range.isEmpty {
            return selection.location <= range.location && range.location <= NSMaxRange(selection)
        }
        if selection.length == 0 { return NSLocationInRange(selection.location, NSRange(location: range.location, length: range.length)) }
        return NSIntersectionRange(selection, NSRange(location: range.location, length: range.length)).length > 0
    }

    private func selectedTokens(in tokens: [LanguageProviderToken]) -> Range<Int> {
        // Provider lexical ranges are ordered and disjoint. Find the overlap
        // without walking the whole token stream on every caret move.
        func firstIndex(where condition: (SourceRange) -> Bool) -> Int {
            var lower = 0
            var upper = tokens.count
            while lower < upper {
                let middle = (lower + upper) / 2
                if condition(tokens[middle].range) { upper = middle } else { lower = middle + 1 }
            }
            return lower
        }
        let lower = firstIndex { $0.upperBound > selection.location }
        if selection.length > 0 {
            return lower..<firstIndex { $0.location >= NSMaxRange(selection) }
        }
        if lower < tokens.count, tokens[lower].range.location <= selection.location {
            return lower..<(lower + 1)
        }
        if lower > 0, tokens[lower - 1].range.upperBound == selection.location {
            return (lower - 1)..<lower
        }
        return lower..<lower
    }

    private func tree(_ presentation: PadSyntaxPresentation) -> some View {
        let inspection = presentation.inspection
        let map = presentation.lineMap
        let (rows, selectedID) = inspection.map {
            visibleRows($0, matching: matchingRow(in: $0)?.id)
        } ?? ([], nil)
        let recoveryAnchor = presentation.recovery.first { isSelected($0.range) }
        return ScrollViewReader { proxy in
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let inspection {
                        Text(coverageDescription(inspection))
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 8)
                    }
                    ForEach(presentation.recovery, id: \.self) { marker in
                        recoveryRow(marker, in: presentation, prefix: "PascalCST").id(AnyHashable(marker))
                    }
                    if inspection?.truncated == true {
                        Text("Some branches are omitted because the display limit was reached.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(rows) { row in
                        let hasChildren = inspection.map {
                            row.id + 1 < $0.rows.count && $0.rows[row.id + 1].depth > row.depth
                        } ?? false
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
                        .id(AnyHashable(row.id))
                    }

                }
                .padding()
            }
            .accessibilityIdentifier("PascalCSTList")
            .defaultScrollAnchor(.topLeading)
            .onChange(of: recoveryAnchor.map(AnyHashable.init) ?? selectedID.map(AnyHashable.init),
                      initial: true) { _, id in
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
