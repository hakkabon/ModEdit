import SwiftUI

/// Always reachable, including for Plain Text and providers without an inspector.
/// The popover explains capabilities without changing the document's language.
@MainActor
struct LanguageServicesButton: View {
    @ObservedObject var model: EditorModel
    @State private var isPresented = false

    var body: some View {
        Button { isPresented.toggle() } label: {
            Image(systemName: "info.circle")
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Language Services")
        .help("Language Services for \(model.format.displayName)")
        .popover(isPresented: $isPresented) {
            LanguageServicesView(model: model)
        }
    }
}

@MainActor
struct LanguageServicesView: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(model.format.displayName) — Language Services").font(.headline)
            Text(model.languageServiceScope).font(.callout)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(EditorLanguageService.Kind.allCases, id: \.self) { kind in
                        let service = model.languageService(kind)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(kind.title).fontWeight(.medium)
                                Spacer()
                                Text(service.status).foregroundStyle(.secondary)
                            }
                            Text(service.explanation).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("Services vary by language and source position. A kit or language server may provide APIs that this editor has not connected.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .font(.system(size: 12))
        .padding(14)
        .frame(width: 440, height: 520, alignment: .topLeading)
    }
}
