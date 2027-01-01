import IncrementalParsing
import ModEditCore
import SwiftUI

// Pascal supplies source spellings for literals and grammar names for these
// lexical categories. Quote the source spellings so they stand apart.
func pascalExpectedTokenList(_ names: [String]) -> String {
    let labels = names.map(pascalExpectedTokenLabel)
    guard let last = labels.last else { return "" }
    switch labels.count {
    case 1: return last
    case 2: return labels[0] + " or " + last
    default: return labels.dropLast().joined(separator: ", ") + ", or " + last
    }
}

private let pascalExpectedTokenPreviewLimit = 4

func pascalExpectedTokenPreview(_ names: [String], preferStatementSeparator: Bool) -> String {
    // A completed label can end with a colon or continue the label list.
    // This pair fits in the preview, so both alternatives stay visible.
    if names.count == 2, names.contains(":"), names.contains(",") {
        return pascalExpectedTokenList([":", ","])
    }
    let remaining = names.count - pascalExpectedTokenPreviewLimit
    guard remaining > 0 else {
        if preferStatementSeparator {
            return pascalExpectedTokenList([";"] + names.filter { $0 != ";" })
        }
        if names.contains("else") {
            return pascalExpectedTokenList(["else"] + names.filter { $0 != "else" })
        }
        return pascalExpectedTokenList(names)
    }
    // An open parenthesis and “not” together with a numeric operand mark
    // an expression start. Identifiers and integers alone also start statements.
    let expectsOperand = names.contains("(") && names.contains("not")
        && names.contains("unsigned_integer")
    // Clause continuations take priority when the parser accepts them,
    // even if expression operators are also viable.
    let priorityOrder = expectsOperand ? [3, 0, 1, 2, 4] : [0, 1, 2, 3, 4]
    let grouped = Dictionary(grouping: names, by: pascalExpectedTokenPriority)
    let ranked = priorityOrder.flatMap { grouped[$0] ?? [] }
    let previewOrder = preferStatementSeparator ? [";"] + ranked.filter { $0 != ";" } : ranked
    let preview = previewOrder.prefix(pascalExpectedTokenPreviewLimit).map(pascalExpectedTokenLabel)
    return preview.joined(separator: ", ") + ", or \(remaining) more"
}

private func pascalExpectedTokenPriority(_ name: String) -> Int {
    switch name {
    case "then", "else", "do", "of", "to", "downto", "until": 0
    case ")", "]", "end", ".": 1
    case ";", ",", ":", ":=": 2
    case "identifier", "unsigned_integer", "unsigned_real", "string_literal": 3
    default: 4
    }
}

private func pascalExpectedTokenLabel(_ name: String) -> String {
    switch name {
    case "unsigned_integer": "unsigned integer"
    case "unsigned_real": "unsigned real"
    case "string_literal": "string literal"
    case "identifier": "identifier"
    default: "“\(name)”"
    }
}

/// The shared excerpt owns clipping, tab expansion and source coordinates.
struct PadDiagnosticRow: View {
    let diagnostic: LanguageProviderDiagnostic
    let message: String
    let excerpt: DiagnosticSourceExcerpt
    let documentName: String
    let selected: Bool
    let expectedPreview: String
    let reveal: () -> Void

    @State private var showsAllExpected = false

    private var severity: (title: String, color: Color) {
        switch diagnostic.severity {
        case .error: ("error", .red)
        case .warning: ("warning", .orange)
        case .information: ("info", .secondary)
        }
    }

    private var sourceLocation: String { "--> \(documentName):\(excerpt.line):\(excerpt.column)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button(action: reveal) {
                VStack(alignment: .leading, spacing: 3) {
                    (Text("\(severity.title): ").bold().foregroundColor(severity.color)
                        + Text(message))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(sourceLocation)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(message)
            .accessibilityHint("\(severity.title), \(sourceLocation)")
            .accessibilityIdentifier("Problem-\(diagnostic.id)")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityValue(selected ? "Selected problem" : "")

            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(excerpt.lines.enumerated()), id: \.element.number) { index, line in
                        if index > 0, line.number > excerpt.lines[index - 1].number + 1 {
                            Text("…").foregroundStyle(.secondary)
                        }
                        excerptLine(line)
                    }
                }
                .font(.system(.caption, design: .monospaced))
            }
            if !expectedPreview.isEmpty {
                Text("expected: " + expectedPreview)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if diagnostic.expected.count > pascalExpectedTokenPreviewLimit {
                Button(showsAllExpected ? "Hide full expected-token list" : "Show all \(diagnostic.expected.count) expected tokens") {
                    showsAllExpected.toggle()
                }
                .font(.caption)
                .accessibilityIdentifier("ProblemExpectedToggle-\(diagnostic.id)")
                if showsAllExpected {
                    Text("Expected " + pascalExpectedTokenList(diagnostic.expected) + ".")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ProblemExpectedFull-\(diagnostic.id)")
                }
            }
        }
        .padding(.vertical, 4)
        .background(selected ? Color.accentColor.opacity(0.22) : .clear)
    }

    private func excerptLine(_ line: DiagnosticSourceExcerpt.Line) -> some View {
        let gutterWidth = CGFloat(String(excerpt.lines.last?.number ?? 1).count + 2) * 9
        return HStack(alignment: .top, spacing: 8) {
            Text("\(line.number) |")
                .foregroundStyle(.secondary)
                .frame(width: gutterWidth, alignment: .trailing)
            VStack(alignment: .leading, spacing: 0) {
                Text(line.prefix + line.marked + line.suffix)
                    .accessibilityIdentifier("ProblemExcerpt-\(diagnostic.id)-\(line.number)")
                HStack(spacing: 0) {
                    // Measure the displayed glyphs so emoji, tabs and
                    // combining marks do not move the underline.
                    Text(line.prefix).hidden().accessibilityHidden(true)
                    if line.insertion {
                        Text("^").foregroundStyle(severity.color)
                    } else {
                        Text(line.marked).hidden()
                            .overlay(alignment: .top) {
                                Rectangle().fill(severity.color).frame(height: 2)
                            }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(line.insertion ? "Insertion point" : "Underlined \(line.marked)")
                .accessibilityIdentifier("ProblemRange-\(diagnostic.id)-\(line.number)")
            }
        }
        .fixedSize()
    }
}
