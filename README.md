# ModEdit

[PL/0 editing, execution and experiment ownership](Docs/PL0ProductBoundaries.md).

Preview ownership: [DOT rendering/export](Docs/DOTRenderingOwnership.md) and
[LaTeX conversion and math](Docs/LaTeXRenderingOwnership.md), and
[Markdown/projected-text HTML](Docs/MarkdownRenderingOwnership.md).

A native macOS text editor for **editing text that renders differently from its
plain-ASCII source**. You type Markdown or LaTeX on the left; a live preview on
the right shows it as headings, emphasis, symbols and mathematics.

**Current version:** <!-- VERSION -->0.41.0 (build 4100)<!-- /VERSION --> · [Versioning and releases](Docs/Versioning.md)

## Open a document

Use **File → Open** to edit an existing file, or create a document and choose its format in the status bar. Markdown, LaTeX and HTML have live previews. Grammar and DOT have diagram previews. AsciiDoc and Org have rendered previews for their supported authoring profiles. Markdown and LaTeX also support rendered editing in the source pane. PL/0 has a parser workbench. Pascal has kit-driven highlighting, Problems/repairs, completion and scoped definition navigation; try the [Pascal architectural trial](Examples/PascalTrial/README.md). JSON, CSS, BibTeX and plain text use the source editor.

In a LaTeX document, the **Sections** bar above the editor follows your scroll
position and provides clickable section context and a heading menu. You can also
open **Parser Inspector → Outline** and click a heading to select its command in the source. Sections, subsections and subsubsections appear in document order, including starred and unfinished headings.

In JSON mode, the **Problems** pane can close nested containers in one edit. For example, if the document ends with `{"items":[1`, choose **Insert ‘]}’** to close the array and its enclosing object.

Place the caret in a LaTeX `\ref{key}` and choose **Go to Definition** to select the matching `\label{key}` in the current document. Forward references work. The **Problems** pane flags unresolved references, duplicate labels, and references with multiple possible targets.

In a saved LaTeX document, **Go to Definition** follows a literal
`\input{chapter}` or `\include{chapter}` and resolves `\ref{key}` into
labels in the included files. Omitted extensions default to `.tex`. Open
documents supply their unsaved text. The include closure refreshes on each
navigation request, so subsequent requests see edits to included labels.
Duplicate labels make navigation ambiguous. This first workflow supports
braced literal paths and UTF-8 files, with a limit of 100 documents and 8 MiB
of source. Problems uses the same include closure as navigation. Filesystem events and open-buffer
changes refresh dependent projects automatically. Unchanged closed files reuse their
loaded sources; see the [project update feed](Docs/LaTeXProjectUpdates.md).

Declare `\bibliography{refs}` or `\addbibresource{refs.bib}` in a saved LaTeX
root to resolve citation keys. **Go to Definition** on a key in
`\cite{first, second}` opens its BibTeX entry. Unsaved bibliography edits update
citation diagnostics. BibTeX source has kit-driven coloring and undoable repairs
in Problems. Try the [citation sample](Examples/LaTeXCitations) or read the
[bibliography guide](Docs/EditorGuide.md#bibliographies-and-citations).

## Build and run

On macOS 13 or later with Swift 6.1 or later:

```sh
swift test
scripts/make-app.sh
open "$(swift build --show-bin-path)/ModEdit.app"
```

The [build guide](Docs/EditorGuide.md#build-run-test) covers release packaging and benchmarks. The [native iPad client](iPad/README.md) supports Markdown, DOT and Pascal authoring through its own app target.

Markdown documents can begin with YAML front matter. Its fields receive grammar-based diagnostics and coloring, remain editable in source, and are omitted from preview/export. See [the supported metadata profile](Docs/MarkdownMetadata.md).

## Architecture

`ModEditCore` contains the shared document/storage, highlighting and preview models for macOS and iOS. `ModEditAppKit` contains the native desktop shell and presentation. The iPad prototype links the core as a Swift package product. See [module boundaries and migration](Docs/CoreSplit.md).

AppKit delivers character edits to [EditorTextView](Sources/ModEditAppKit/UI/EditorTextView.swift). Its coordinator reports each UTF-16 edit to the document model before scheduling highlighting or updating the rendered projection. This ordering keeps selection, undo and saved text in source coordinates.

[Markdown-LanguageKit](https://github.com/hakkabon/Markdown-LanguageKit) provides incremental Markdown parsing. Its independent RenderedTextCore product describes how source ranges map to displayed text. In source mode, [EditorHighlightScheduler](Sources/ModEditAppKit/Highlighting/EditorHighlightScheduler.swift) schedules dirty lines and carries multiline scanner state forward. In rendered mode, [EditorRenderedProjection](Sources/ModEditAppKit/Rendering/EditorRenderedProjection.swift) turns the projection into attributes, glyph substitutions and image attachments. Preview renderers produce separate output for display and export.

Formats connect the editor to highlighting, previews and language services. Start with [adding a format](Docs/EditorGuide.md#adding-a-format) to extend the editor.

Click **Language Services** (the toolbar’s information-circle button) to see the selected language’s services, limits and unavailable-command explanations. See [the service guide and provider contract](Docs/LanguageServices.md).

## Further reading

- [Language-kit authoring surface and Pascal maintenance review](Docs/PascalArchitectureTrial.md#step-1-authoring-surface-consolidation)

- [Read-only Pascal CST inspector](Docs/PascalCSTInspector.md)
- [Language-service audit and command boundaries](Docs/LanguageServiceAudit.md)
- [Tested format capabilities](Docs/Capabilities.md) and [release checks](Docs/ReleaseConsolidation.md)
- [Editor guide, architecture and known limitations](Docs/EditorGuide.md)
- [PL/0 workbench](Docs/EditorGuide.md#pl0-parsing-workbench) and [language experiments](Docs/EditorGuide.md#language-experiment-protocol)
- [LaTeX grammar adoption decision](Docs/LaTeXGrammarAdoption.md)
- [Document storage scaling and measurements](Docs/DocumentStorageScaling.md)
- [Projection profiling and measured improvements](Docs/ProjectionPerformance.md)
- [Parser and projection materialization](Docs/MaterializationPerformance.md)
- [Regex input and diagnostic-array profiles](Docs/RegexInputAndArrayPerformance.md)
- [Warm-edit projection reuse](Docs/WarmEditPerformance.md)
- [Parser and source-map materialization](Docs/ParserMapMaterialization.md)
- [Development history and roadmap](Docs/DevelopmentHistory.md)
- [License](LICENSE)
