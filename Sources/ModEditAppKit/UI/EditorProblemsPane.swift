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
        let position = model.lineAndColumn(at: problem.range.location)
        let severity: (title: String, icon: String, color: Color) = switch problem.severity {
        case .error: ("Error", "xmark.circle.fill", .red)
        case .warning: ("Warning", "exclamationmark.triangle.fill", .orange)
        case .information: ("Information", "info.circle", .secondary)
        }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button {
                model.revealSourceRange(problem.range)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: severity.icon).foregroundStyle(severity.color)
                        .accessibilityLabel(severity.title)
                    Text("\(position.line):\(position.column)")
                        .monospacedDigit().foregroundStyle(.secondary)
                    if let source { Text(source).foregroundStyle(.secondary) }
                    Text(problem.message)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Reveal source location")
            actions()
        }
    }
}
