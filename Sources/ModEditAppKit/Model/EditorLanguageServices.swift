import IncrementalParsing
import ModEditCore

/// Presentation of the installed native adapter, not another language-service
/// protocol. Read the same gates used by commands; never start a parser here.
struct EditorLanguageService: Identifiable, Equatable {
    enum Kind: String, CaseIterable {
        case highlighting, problems, repairs, completion, definition, formatting
        case preview, renderedEditing, inspector, structure, buildRun, hover, references, rename

        var title: String {
            switch self {
            case .highlighting: "Syntax coloring"
            case .problems: "Problems"
            case .repairs: "Suggested repairs"
            case .completion: "Complete"
            case .definition: "Go to Definition"
            case .formatting: "Format Document"
            case .preview: "Preview"
            case .renderedEditing: "Rendered editing"
            case .inspector: "Inspector"
            case .structure: "Expand Selection / Fold"
            case .buildRun: "Build / Run"
            case .hover: "Hover"
            case .references: "Find References"
            case .rename: "Rename"
            }
        }
    }
    let id: Kind
    let supported: Bool
    let enabled: Bool
    let explanation: String
    var status: String { enabled ? "Available" : supported ? "Unavailable now" : "Not supported" }
}

@MainActor
extension EditorModel {
    var languageServiceScope: String {
        // These describe the shipped editor profiles. They must not imply that
        // a standalone kit/LSP API has been connected to this native adapter.
        switch format.id {
        case "pascal": "Core Pascal: declarations precede begin; inline var declarations are unsupported. Record navigation and member completion cover explicit array/pointer selectors. Unknown-field diagnostics require clean, unambiguous syntax; this is not a general type checker."
        case "pl0": "Core PL/0, with its own grammar and compiler/VM. Pascal source requires the Pascal provider."
        case "latex": "LaTeX editing and preview profile, not a full TeX typesetting engine. Includes labels, citations and project-file navigation. The native adapter exposes fewer queries than the standalone LaTeX language server."
        case "markdown": "Markdown prose, reference links and footnotes, YAML front matter and supported embedded regions. Native queries serve prose bindings; they do not expose every embedded kit command."
        case "html": "HTML coloring and preview. Problems and repairs cover embedded CSS/JSON; full HTML validation and JavaScript language services are not supplied."
        case "json": "JSON syntax, diagnostics, supported delimiter repairs and formatting. No symbol navigation."
        case "css": "CSS syntax and recovery profile; no browser style evaluation or symbol navigation."
        case "dot": "Graphviz DOT syntax, repairs and graph preview. SVG/PDF export controls are in the graph preview."
        case "grammar": "Grammar authoring with railroad preview and example checking. This is not a programming-language execution mode."
        case "bibtex": "Bibliography entries, fields and delimiter repairs. LaTeX project citation navigation is provided through the LaTeX workflow."
        case "asciidoc": "Bounded AsciiDoc authoring profile. Includes and executable macros are not evaluated; unsupported constructs can remain literal. This is not full AsciiDoc compatibility."
        case "org": "Bounded Org authoring profile. Includes, Babel execution and agenda features are not supplied."
        case "plaintext": "Plain text editing without syntax coloring, parser diagnostics or language queries."
        default: "Services below describe the selected native editor provider. Availability does not imply complete language-standard support."
        }
    }

    func languageService(_ kind: EditorLanguageService.Kind) -> EditorLanguageService {
        let capabilities = registry.provider(withID: format.id)?.descriptor.capabilities ?? []
        func row(_ supported: Bool, enabled: Bool? = nil, _ available: String, _ unavailable: String) -> EditorLanguageService {
            .init(id: kind, supported: supported, enabled: supported && (enabled ?? true),
                  explanation: supported ? available : unavailable)
        }
        switch kind {
        case .highlighting:
            return row(capabilities.contains(.syntaxHighlighting), "Colors supported source constructs automatically.", "This provider has no syntax coloring.")
        case .problems:
            return row(supportsProblems, "Open Problems below the source to inspect diagnostics and jump to their ranges.", "This provider has no parser diagnostics.")
        case .repairs:
            return row(capabilities.contains(.recovery), "Problems offers supported repairs when available. Dimmed insert hints are virtual text, not source characters. Not every error has a repair.", "This provider supplies no recovery actions.")
        case .completion:
            return row(supportsCompletion, "Use Complete in the status bar or Control-Space. Suggestions depend on the caret context.", "This native adapter has no completion service.")
        case .definition:
            return row(supportsDefinition, "Use Go to Definition in the status bar on a supported reference.", "This native adapter has no definition navigation.")
        case .formatting:
            return row(capabilities.contains(.formatting), enabled: canFormatDocument,
                isFormattingDocument ? "Formatting is already running." : "Use Edit > Format Document. Source is not automatically reformatted while typing.", "This provider has no document formatter.")
        case .preview:
            return row(format.supportsPreview, "Use Preview in the toolbar. Rendering depends on the supported source profile and document limits.", "This language has no rendered preview. Diagnostics remain in Problems.")
        case .renderedEditing:
            return row(supportsRenderedEditing, enabled: canUseRenderedEditing,
                canUseRenderedEditing ? "Use Rendered Editing in the toolbar; the caret line stays editable as source." : "This document exceeds the rendered-editing size limit. Source editing remains available.", "This format has no hybrid rendered editing.")
        case .inspector:
            return row(supportsInspector, supportsSyntaxInspection ? "Use Parser Inspector for the native CST/forest. Recovery, partial syntax and ambiguity are labeled; locations select original source." : "Use Parser Inspector in the toolbar. Inspection preserves the selected language.", "No inspector is connected for this language. It will not be replaced by the PL/0 inspector.")
        case .structure:
            return row(["pl0", "latex"].contains(format.id), enabled: supportsSyntaxEditing,
                isRenderedEditingActive ? "Switch to source editing to expand selections or fold syntax." : "Use the Edit menu to expand a syntax selection or fold source.", "Syntax selection and folding are not connected for this language.")
        case .buildRun:
            return row(format.id == "pl0", enabled: !isBuilding, isBuilding ? "A build is running." : "Use Build in Problems and Run in the PL/0 workbench.", "This editor has no build/run workflow for this language.")
        case .hover, .references, .rename:
            return row(false, "", "No dedicated native \(kind.title) command is connected. A kit or standalone language server may expose more services.")
        }
    }
}
