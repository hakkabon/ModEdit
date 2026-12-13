import ModEditCore
import SwiftUI

/// One editor window: source editor on the left, optional live preview on the right.
@MainActor
struct EditorRootView: View {
    /// The window controller owns the model, so this is `@ObservedObject`, not
    /// `@StateObject`: recreating the view must not create a second model.
    @ObservedObject var model: EditorModel

    var body: some View {
        let renderer = model.format.makePreviewRenderer()
        VStack(spacing: 0) {
            HSplitView {
                VSplitView {
                    VStack(spacing: 0) {
                        if model.format.id == "latex", model.canUseRenderedEditing {
                            LaTeXSectionContextBar(model: model, inspection: model.projectionInspection)
                        }
                        EditorTextView(model: model).frame(minHeight: 120)
                    }
                    if model.showProblems, model.supportsProblems {
                        EditorProblemsPane(model: model)
                            .frame(minHeight: 85, idealHeight: 170)
                    }
                }
                .frame(minWidth: 300)
                if model.showPreview, model.format is DOTFormat {
                    DOTPreviewPane(model: model)
                        .frame(minWidth: 300)
                } else if model.showPreview, let renderer {
                    VSplitView {
                        PreviewPane(renderer: renderer,
                                    revision: model.textRevision,
                                    source: { model.previewSnapshot(upTo: PreviewPane.maximumSourceLength) },
                                    baseURL: model.resourceBaseURL,
                                    scrollRequest: model.previewScrollRequest,
                                    synchronizesScroll: model.format.supportsPreviewSourceMapping,
                                    onScrollToLine: { model.scrollEditor(toPreviewLine: $0) })
                            .frame(minHeight: 120)
                        if model.format is GrammarFormat {
                            ScrollView { GrammarExamplesPane(model: model) }
                                .frame(minHeight: 180, idealHeight: 340)
                        }
                    }
                    .frame(minWidth: 300)
                }
                if model.showWorkbench, model.supportsRenderedEditing {
                    ProjectionInspector(model: model, inspection: model.projectionInspection)
                } else if model.showWorkbench, model.supportsSyntaxInspection {
                    ParserSyntaxInspector(model: model)
                } else if model.showWorkbench, model.format.id == "pl0" {
                    PL0WorkbenchPane(revision: model.textRevision,
                                     edit: model.lastSourceEdit,
                                     model: model,
                                     source: { model.textSnapshot() },
                                     lineAndColumn: model.lineAndColumn(at:),
                                     reveal: model.revealSourceRange)
                }
            }
            EditorStatusBar(model: model, formatID: formatID)
        }
        .task(id: "\(model.format.id):\(model.textRevision)") {
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            await model.refreshLanguageDiagnostics()
        }
    }

    private var formatID: Binding<String> {
        Binding(
            get: { model.format.id },
            set: { id in
                if let provider = model.registry.provider(withID: id) {
                    model.setFormat(provider.documentFormat)
                }
            })
    }
}

@MainActor
private struct EditorStatusBar: View {
    @ObservedObject var model: EditorModel
    let formatID: Binding<String>
    @State private var completions: [EditorCompletionSuggestion] = []
    @State private var showsCompletions = false
    @State private var showsDefinitionFeedback = false

    var body: some View {
        HStack(spacing: 14) {
            Text("\(model.cursorLine):\(model.cursorColumn)")
                .monospacedDigit()
                .frame(minWidth: 52, alignment: .leading)
                .accessibilityLabel("Cursor line \(model.cursorLine), column \(model.cursorColumn)")

            Picker("Text type", selection: formatID) {
                ForEach(model.registry.allProviders, id: \.descriptor.id) { provider in
                    Text(provider.descriptor.displayName).tag(provider.descriptor.id)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()

            Text("Tab Size: \(model.tabSize)")
                .foregroundStyle(.secondary)

            if model.supportsRenderedEditing {
                Button {
                    model.toggleRenderedEditing()
                } label: {
                    Label("Rendered",
                          systemImage: model.isRenderedEditingActive
                            ? "textformat" : "text.alignleft")
                        .foregroundStyle(model.isRenderedEditingActive
                            ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(!model.canUseRenderedEditing)
                .help(model.canUseRenderedEditing
                    ? "Show rendered text while keeping the caret line editable"
                    : "Rendered editing is unavailable for very large documents")
            }

            if model.supportsProblems {
                Button {
                    model.showProblems.toggle()
                } label: {
                    Label(model.problemsStatusTitle,
                          systemImage: model.showProblems ? "chevron.down" : "chevron.up")
                }
                .fixedSize()
                .help(model.languageAnalysisFailure ?? (model.showProblems ? "Hide Problems" : "Show Problems"))
            }

            if model.supportsCompletion {
                Button("Complete") {
                    Task {
                        let revision = model.textRevision, format = model.format.id, selection = model.selection
                        let result = await model.completionSuggestions()
                        guard revision == model.textRevision, format == model.format.id, selection == model.selection else { return }
                        completions = result
                        showsCompletions = true
                    }
                }
                .keyboardShortcut(" ", modifiers: [.control])
                .popover(isPresented: $showsCompletions) {
                    ScrollView {
                        VStack(alignment: .leading) {
                            Text("\(model.format.displayName) — Complete").font(.headline)
                            if completions.isEmpty {
                                Text(model.languageQueryFeedback[.completion] ?? "Language analysis is not ready. Try again.")
                            }
                            ForEach(completions) { suggestion in
                                Button(suggestion.item.label) {
                                    model.acceptCompletion(suggestion)
                                    showsCompletions = false
                                }
                                .help(suggestion.item.detail)
                            }
                        }
                        .padding()
                    }
                    .frame(maxHeight: 240)
                }
            }
            if model.supportsDefinition {
                Button("Go to Definition") {
                    Task {
                        let revision = model.textRevision, format = model.format.id, selection = model.selection
                        let found = await model.goToDefinition()
                        guard revision == model.textRevision, format == model.format.id, selection == model.selection || found else { return }
                        showsDefinitionFeedback = !found
                    }
                }
                .popover(isPresented: $showsDefinitionFeedback) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(model.format.displayName) — Go to Definition").font(.headline)
                        Text(model.languageQueryFeedback[.definition] ?? "Language analysis is not ready. Try again.")
                    }.padding()
                }
            }

            Spacer(minLength: 20)

            Text(model.isDocumentDirty ? "DOCUMENT DIRTY" : "DOCUMENT CLEAN")
                .font(.caption.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(model.isDocumentDirty ? Color(red: 0.85, green: 0.20, blue: 0.10)
                                                       : Color(red: 0.38, green: 0.48, blue: 0.08),
                            in: Capsule())
                .accessibilityLabel(model.isDocumentDirty ? "Document dirty" : "Document clean")
        }
        .onChange(of: model.format.id) { _ in
            showsCompletions = false; showsDefinitionFeedback = false; completions = []
        }
        .onChange(of: model.textRevision) { _ in
            showsCompletions = false; showsDefinitionFeedback = false; completions = []
        }
        .font(.system(size: 12))
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}
