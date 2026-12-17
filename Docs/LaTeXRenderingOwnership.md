# LaTeX preview conversion

LaTeX-LanguageKit's optional `LaTeXRendering` product owns the conversion from
parser syntax to HTML and static MathML. ModEdit hosts the output.

| Owner | Responsibility |
| --- | --- |
| `LaTeXLanguage` | Source parsing, incremental syntax reuse and delimiter recovery. |
| `LaTeXRendering` | `LaTeXHTML.render`, `LaTeXMath.formulas`, bounded formula cache, JavaScriptCore/KaTeX execution and the licensed KaTeX resource bundle. |
| ModEditCore | Markdown's run-to-formula adapter, generic snapshot diff, retained preview parser session and shared HTML page/security policy. |
| ModEditAppKit | Preview scheduling, WebKit presentation, cancellation, document URL and export UI. |

The small public rendering API has two entry points:

- `LaTeXHTML.render(source)` for a one-off conversion, or
  `LaTeXHTML.render(source, syntax: syntax)` to reuse already parsed syntax.
- `LaTeXMath.formulas(nodes, source: source as NSString)` for clients such as
  Markdown that embed math in their own source model. Formula source ranges and
  node indices refer to the supplied snapshot and array slice, including its
  original indices. The source and syntax must belong to the same revision.

The result is a body fragment, not a page or a WebKit view. ModEdit adds
`PreviewPage.wrap`; the kit knows nothing about editor models or document tabs.
The existing supported-command subset and recovery behavior are preserved.
This extraction does not replace the production parser or claim full TeX support.

## Maintenance boundaries

`LaTeXHTML`, the formula cache, KaTeX execution, formula extraction and the KaTeX
JavaScript/license files have been removed from ModEdit. There is one source
copy, in the kit. Parser and language-server targets do not depend on the
rendering target or acquire its JavaScriptCore dependency.

`MarkdownMath` remains a small adapter in ModEditCore because it works with
Markdown rendered runs: it excludes code/images/HTML, translates paragraph-local
formula ranges and preserves Markdown attributes. It delegates actual TeX
parsing to `LaTeXParser` and formula conversion to `LaTeXMath`. Moving it into the
LaTeX kit would introduce a dependency on Markdown's projection model.

The existing `LaTeXPreviewSession` stays with the client. It converts the editor's
whole-source snapshots into incremental parser calls and caches identical
snapshots. Its generic `SourceDiff` also serves editor storage and iPad changes;
it is not copied into the language kit. No new session framework is introduced.

## Resource packaging

`LaTeX-LanguageKit_LaTeXRendering.bundle/KaTeX` contains the unchanged KaTeX
0.19.1 JavaScript and license. The kit resolves its own bundle for command-line
clients, packaged macOS apps and iOS consumers, without an editor-specific name.
WebKit receives static MathML; no page JavaScript or network fetch is required.
Existing expansion, formula-length, cache entry and byte limits are preserved.

ModEdit's resource verifier now requires the kit bundle, JavaScript and license
and compares packaged resources with build products. After switching ownership,
a clean build removes any obsolete ModEditCore resource bundle from old builds.

## Release handoff

This is a local candidate for **LaTeX-LanguageKit 0.4.8**, not a published API.
ModEdit temporarily edits that dependency to the sibling checkout. Its public
minimum remains 0.4.7 until a release is available; the new product does not exist
in that published tag. Do not remove the override or publish this ModEdit
integration before publishing the kit.

After publishing 0.4.8:

1. Raise ModEdit's `Package.swift` minimum and `Release/EcosystemVersions.json`
   entry to 0.4.8.
2. Unedit LaTeX-LanguageKit, resolve and commit the public `Package.resolved`.
3. Build the normal iPad project and retain its updated public lockfile.
4. Run the standard app packaging/resource check and preview integration tests.

Candidate checks use the edited SwiftPM dependency and a temporary Xcode
workspace referencing the iPad project and local kit. No local tags or public
Git remotes are modified.

## Candidate validation

The kit suite passes 85 tests and the editor suite passes 455 tests. Conversion
and formula-cache cases moved to the kit rather than being duplicated in the
editor. The packaged resource check passes with seven bundles and ten files,
and rejects a missing KaTeX license. These are automated checks, not a claim of
manual visual testing on a device.
The iPad simulator app also builds for arm64 and x86_64 against the local
rendering candidate. Public lockfiles are retained until the kit release is
available; the temporary SwiftPM edit is still required.
