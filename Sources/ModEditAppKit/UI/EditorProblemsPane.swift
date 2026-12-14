import ModEditCore
import IncrementalParsing
import SwiftUI

@MainActor
struct EditorProblemsPane: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Problems").font(.headline)
                Spacer()
                if model.format.id == "pl0" {
                    if model.isBuilding {
                        ProgressView().controlSize(.small)
                            .accessibilityLabel("Building")
                    } else if let result = model.buildResult {
                        Text(result.succeeded ? "Build succeeded" : "Build failed")
                            .foregroundStyle(.secondary)
                    }
                    Button("Build") { Task { await model.buildPL0() } }
                        .disabled(model.isBuilding)
                }
                Button {
                    model.showProblems = false
                } label: {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel("Hide Problems")
                .help("Hide Problems")
            }
            .controlSize(.small)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.bar)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if let failure = model.languageAnalysisFailure {
                        HStack {
                            Text(failure).foregroundStyle(.secondary)
                            Button("Retry") { Task { await model.refreshLanguageDiagnostics() } }
                        }
                    }
                    if let analysis = model.languageAnalysis {
                        let replacements = model.suggestedReplacements
                        let fixes = fixesByRow(analysis, replacements: replacements)
                        ForEach(Array(analysis.diagnostics.enumerated()), id: \.offset) { index, problem in
                            row(problem, source: nil) {
                                ForEach(fixes[index] ?? [], id: \.self) { fix in
                                    if let replacement = replacements[fix] {
                                        let position = model.lineAndColumn(at: fix.range.location)
                                        Button(fixLabel(fix.action, replacement: replacement)) {
                                            model.applySuggestedFix(fix, revision: analysis.revision.rawValue)
                                        }
                                        .controlSize(.small)
                                        .help("Apply repair at \(position.line):\(position.column)")
                                    }
                                }
                            }
                        }
                    }
                    if let build = model.buildResult {
                        ForEach(Array(build.diagnostics.enumerated()), id: \.offset) { _, problem in
                            row(problem, source: "Build") { EmptyView() }
                        }
                    }
                    if model.problemCount == 0, model.languageAnalysisFailure == nil {
                        Text(model.languageAnalysis == nil ? "Checking source…" : "No problems")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.system(size: 12))
        .onChange(of: model.languageAnalysis?.revision.rawValue) { revision in
            if let revision { model.didPresentProblems?(revision) }
        }
    }

    private func fixesByRow(_ analysis: LanguageProviderAnalysis,
                            replacements: [LanguageProviderRecoveryEdit: String]) -> [Int: [LanguageProviderRecoveryEdit]] {
        // Equal missing delimiters at EOF can share a diagnostic ID. Keep
        // each button on its first matching row, in provider preference order.
        let rows = Dictionary(analysis.diagnostics.enumerated().map { ($0.element.id, $0.offset) },
                              uniquingKeysWith: min)
        var seen = Set<LanguageProviderRecoveryEdit>()
        var result: [Int: [LanguageProviderRecoveryEdit]] = [:]
        for fix in analysis.recoveryEdits {
            guard let id = fix.diagnosticID, let row = rows[id], replacements[fix] != nil,
                  seen.insert(fix).inserted else { continue }
            result[row, default: []].append(fix)
        }
        return result
    }

    private func fixLabel(_ action: LanguageProviderRecoveryAction, replacement: String) -> String {
        switch action {
        case .insert: "Insert ‘\(replacement)’"
        case .replace(_, let range, _) where range.length == 0: "Insert ‘\(replacement)’"
        case .delete: "Delete"
        default: "Replace with ‘\(replacement)’"
        }
    }

    private func row<Actions: View>(
        _ problem: LanguageProviderDiagnostic,
        source: String?,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        let excerpt = model.diagnosticExcerpt(in: problem.range)
        let severity: (title: String, color: Color) = switch problem.severity {
        case .error: ("error", .red)
        case .warning: ("warning", .orange)
        case .information: ("info", .secondary)
        }
        return VStack(alignment: .leading, spacing: 5) {
            Button {
                model.revealSourceRange(problem.range)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    (Text("\(severity.title): ").foregroundColor(severity.color).bold()
                        + Text(problem.message))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("--> \(model.documentURL?.lastPathComponent ?? "Untitled"):\(excerpt.line):\(excerpt.column)"
                        + (source.map { " [\($0)]" } ?? ""))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Reveal source location")
            // Horizontal scrolling preserves source indentation instead of
            // wrapping code independently of its range underline.
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(excerpt.lines.enumerated()), id: \.offset) { index, line in
                        if index > 0, line.number > excerpt.lines[index - 1].number + 1 {
                            Text("…").foregroundStyle(.secondary)
                        }
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(line.number) |")
                                .foregroundStyle(.secondary)
                                .frame(width: CGFloat(String(excerpt.lines.last?.number ?? 1).count + 2) * 9,
                                       alignment: .trailing)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(line.prefix + line.marked + line.suffix)
                                HStack(spacing: 0) {
                                    // Hidden text measures the same glyphs as
                                    // the source: emoji and combining marks
                                    // must not shift the underline to the right.
                                    Text(line.prefix).hidden()
                                    if line.insertion {
                                        Text("^").foregroundStyle(severity.color)
                                    } else {
                                        Text(line.marked).hidden()
                                            .overlay(alignment: .top) {
                                                Rectangle().fill(severity.color).frame(height: 2)
                                            }
                                    }
                                }
                                .accessibilityHidden(true)
                            }
                        }
                        .fixedSize()
                    }
                }
                .font(.system(size: 12, design: .monospaced))
                .padding(.bottom, 3)
            }
            .accessibilityLabel("Source excerpt at line \(excerpt.line), column \(excerpt.column)")
            if !problem.expected.isEmpty {
                Text("expected: " + problem.expected.joined(separator: ", "))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack { actions() }
        }
        .padding(.vertical, 4)
    }
}
