# Language services: provider-to-editor audit

This audit covers the 13 providers installed in macOS ModEdit. The checked
[capability matrix](Capabilities.md) and its
[machine-readable source](../Release/EditorCapabilities.json) distinguish provider
facilities from working native commands. They describe the supported language
profiles, rather than complete implementations of their language standards.

## Findings and corrections

| Finding | Result |
| --- | --- |
| The broad `.semantics` flag was used to enable completion and definition together | Native adapters now opt into those commands independently. Defaults are unavailable; unsupported model actions return without invoking a session. |
| Markdown completion worked through its provider but its button was hidden | The existing Complete command is exposed for Markdown, alongside PL/0 and Pascal. |
| The bundled LaTeX session implements definition, but not completion | Native LaTeX exposes definition only. Its separate language-kit LSP server supports more services. |
| Plain Text and raw JavaScript islands advertised syntax highlighting without rules or a scanner | Those false highlighting claims are removed. |
| Inspection could select PL/0 for another language | The preceding correction preserves the language and disables unsupported inspectors; the audit retains regression coverage. |

The new command availability belongs to the editor adapters. It describes what
those adapters forward and the UI exposes, not a second declaration of Pascal,
Markdown or LaTeX grammar policy. No shared protocol or language-kit release is
changed by this increment.

## Meaning of each service

- **Highlighting:** source coloring. Plain Text has none. Raw script islands
  have source coordinates, not a JavaScript language implementation.
- **Diagnostics and recovery:** Problems receives provider diagnostics. Quick
  fixes and virtual insertion hints appear only when a supported concrete repair
  is produced; they are not guaranteed for every error. HTML receives CSS/JSON
  island diagnostics, not complete host HTML validation.
- **Completion and definition:** see the native command table. A supported
  command can legitimately return no suggestions or no definition at a position.
  Embedded Markdown regions do not inherit every native command of their child
  kit; the current query path serves host prose bindings.
- **Semantics:** a broad provider family, not a promise that completion, hover,
  references and rename are all implemented in every adapter. Pascal has
  provider-level hover, references and semantic tokens; their existence does not
  make them dedicated native UI commands. Its unknown-field check remains a
  narrow diagnostic trial, not general type checking.
- **Preview/export:** renderer availability is an editor presentation contract.
  Grammar railroad and DOT graph previews are supplied by host integrations even
  though their kits do not advertise an HTML-preview session API. DOT has its
  own SVG/PDF path; ordinary preview export uses the selected HTML renderer.
- **Formatting:** PL/0 and JSON expose the Edit menu Format command. Formatting
  is not automatic correction of source while typing.
- **Structure and inspection:** PL/0 has the CST/compiler workbench. Markdown
  and LaTeX have projection/recovery inspection; LaTeX also has a section outline.
  Expand Selection/Fold are implemented for PL/0 and LaTeX source mode, and are
  disabled while hybrid rendered editing is active. Pascal now has a read-only [native CST/forest inspector](PascalCSTInspector.md).
- **Compilation/execution:** only PL/0 exposes a native build/run workflow. Its
  dedicated compiler/VM integration is separate from generic tooling-session
  query methods. Other languages do not inherit a Run command from `.semantics`.
- **Incrementality:** inspect operation evidence, not just a capability flag.
  Incremental tokenization, parsing, projection and semantic computation are
  independent; recovery and some semantic work still use fresh computation.

## Evidence and remaining work

`ReleaseCapabilitiesTests` checks the installed registry and model command gates
against the versioned matrix. Behavioral cases resolve real bindings and obtain
completion results from PL/0, Pascal, Markdown and LaTeX adapters as applicable;
unsupported native queries must not invoke a default unsupported session.
Existing integration campaigns exercise formatting, repair application, preview
rendering, selection/folding, compilation and stale-result protection.

The subsequent [Language Services increment](LanguageServices.md) adds the
summary, unavailable-action explanations and clearer query/analysis feedback.
Native hover/reference/rename UI and additional transport adoption remain
separate work. The iPad client has its own narrower feature set; the
macOS table is not an iPad capability promise.


## Validation result

All 437 editor tests pass. After extending the snapshot to all ten shared
capability flags, all three focused `ReleaseCapabilitiesTests` also pass for
all 13 providers, and generated capability documentation passes its freshness
check. Runtime changes total 22 net Swift lines including comments, across four
existing files; no new runtime files, shared package releases or dependency
changes are needed. ModEdit remains uncommitted and unpushed.
