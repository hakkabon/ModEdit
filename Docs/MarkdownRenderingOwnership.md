# Markdown and projected-text HTML conversion

The optional `MarkdownRendering` product in Markdown-LanguageKit owns the
existing Markdown-to-HTML and projected-text-to-HTML conversion. ModEdit hosts
its output. This moves the implementation rather than adding a new rendering
framework or a second parser pipeline.

| Product / client | Responsibility |
| --- | --- |
| `RenderedTextCore` | Validated blocks, runs, attributes, source/display map; Foundation only. |
| `MarkdownLanguage` | Markdown parsing, incremental projection and recovery. |
| `MarkdownRendering` | `MarkdownHTML`, shared `RenderedHTML`, Markdown math bridging, escaping and link/image serialization. |
| LaTeX-LanguageKit / `LaTeXRendering` | Recovered formula extraction, KaTeX runtime, static MathML, cache and resource bundle. |
| ModEdit | Retained sessions, source limits, scheduling, page/security policy, WebKit/scroll interaction and export UI. |

## Two existing entry points

`MarkdownHTML.render(source, sourceAnchors:baseURL:)` is the one-off source
entry point. `RenderedHTML.render(document, sourceAnchors:allowsLocalImages:)`
accepts an already validated `RenderedDocument`, including one from another
producer. It does not reparse the source as Markdown. ModEdit's retained
`MarkdownAuthoringSession` uses this second entry point so conversion preserves
the incremental projection's reuse work.

Both return body fragments. ModEdit wraps them with `PreviewPage`; the kit does
not depend on editor types or browser views. Source anchors are generated from
UTF-16 source offsets and remain one-based across LF, CRLF, CR and Unicode.
Table/list reconstruction, escaping, local-image options and math behavior are
preserved. Raw HTML stays literal text, unsafe links stay text, and remote images
stay alt text. The host still decides whether a document directory is available
and whether to enable source anchors.

`MarkdownMath` belongs with this conversion because it groups Markdown runs,
excludes code/images/HTML and translates paragraph-local formula ranges. It
calls the existing LaTeX parser and published `LaTeXMath` API; it does not copy
KaTeX, formula recovery or the formula cache. The LaTeX kit has no dependency on
Markdown. Math resources remain solely in the LaTeX rendering bundle.

## Maintenance and dependency scope

ModEdit's `MarkdownHTML.swift`, `RenderedHTML.swift` and `MarkdownMath.swift` are
removed. There are no forwarding converter implementations in the editor.
Call sites import `MarkdownRendering` explicitly.

One optional product holds both converter entry points. `RenderedTextCore`,
`MarkdownLanguage` and `MarkdownLanguageTooling` do not depend on its target.
SwiftPM still resolves LaTeX as a package-level dependency, even when a consumer
selects only a parser product; parser/LSP targets do not link JavaScriptCore or
the rendering resources. There is no deployment-target change.

## Release handoff

The LaTeX 0.4.8 handoff is completed here: ModEdit's minimum and ecosystem
snapshot name that public release, and its old LaTeX edit is removed.

`MarkdownRendering` is a local candidate for Markdown-LanguageKit **0.2.4**.
ModEdit temporarily edits only Markdown-LanguageKit. The public Markdown
minimum remains 0.2.3 until a new release exists; that tag does not contain the
new product. The candidate therefore requires the temporary override.

After publication:

1. Raise ModEdit's Markdown minimum and ecosystem snapshot to the new tag.
2. Unedit Markdown-LanguageKit, resolve and retain its public lockfile revision.
3. Build the normal iPad project and retain its updated public lockfile.
4. Run app packaging/resource verification and preview integration checks.

Candidate iPad builds use a temporary workspace referencing the iPad project
and local Markdown kit. No public tags or Git remotes are modified.

## Validation

The kit passes 147 tests, including the moved conversion suite, direct supplied-
projection semantics and incremental/fresh HTML equivalence. The editor passes
419 tests; its conversion checks now exercise hosting and retained-session
integration rather than duplicate the kit's pure conversion suite. The iPad
simulator app builds for arm64 and x86_64. App resource verification passes with
seven bundles and ten files and rejects a missing KaTeX license. No manual
visual validation on a device is claimed.

After declaring the test target's kit dependency explicitly, both focused
hosting checks pass again. LaTeX 0.4.8 uses its public GitHub revision; only
Markdown-LanguageKit is edited locally.
