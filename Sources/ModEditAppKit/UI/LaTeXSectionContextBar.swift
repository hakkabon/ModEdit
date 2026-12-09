import ModEditCore
import SwiftUI

/// Fixed-height navigation stays above the source viewport. Scrolling changes
/// only the path, never the source selection, editor focus or scroll position.
@MainActor
struct LaTeXSectionContextBar: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var inspection: ProjectionInspection

    var body: some View {
        let snapshot = inspection.snapshot
        let current = snapshot?.format == "latex" && snapshot?.revision == model.textRevision
            && snapshot?.revision == model.documentTextGeneration
        let sections: [LaTeXSection] = {
            if current, let snapshot, case .latex(_, _, let sections) = snapshot.projection { return sections }
            return []
        }()
        let path = LaTeXSectionContext.path(in: sections, at: model.visibleSourceOffset)
        HStack(spacing: 8) {
            Menu {
                ForEach(sections) { section in
                    Button(String(repeating: "  ", count: section.level) + title(section)) {
                        if let snapshot { model.revealLaTeXSection(section, revision: snapshot.revision) }
                    }
                }
            } label: {
                Label("Sections", systemImage: "list.bullet.indent")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(sections.isEmpty)
            .help("Jump to a LaTeX section")

            ForEach(path) { section in
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                Button(title(section)) {
                    if let snapshot { model.revealLaTeXSection(section, revision: snapshot.revision) }
                }
                .buttonStyle(.plain)
                .lineLimit(1)
                .help("Go to \(title(section))")
                .accessibilityLabel("Go to section \(title(section))")
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 10)
        // Reserving the same height when the path is empty prevents a heading
        // crossing the viewport edge from moving the viewport itself.
        .frame(height: 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func title(_ section: LaTeXSection) -> String {
        section.title.isEmpty ? "Untitled section" : section.title
    }
}
