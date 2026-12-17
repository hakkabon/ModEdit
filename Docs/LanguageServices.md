# Language services and the provider contract

## Find out what the selected language can do

Click **Language Services** (the information-circle button in the toolbar).
It is available even for Plain Text and languages without a parser inspector.
The summary follows the selected language without changing it. It shows:

- The supported editing profile and important limits.
- Available native services, with the command or control that opens them.
- Unsupported services and the reason they are unavailable.
- Temporary restrictions, such as rendered-editing size limits or syntax folding
  while hybrid editing is active. These are distinct from unsupported services.

Disabled Inspector, Preview and Rendered Editing toolbar controls use the same
explanations in their tooltips. Edit menu formatting and structural commands also
have explanations. See the [checked capability tables](Capabilities.md) and
[audit findings](LanguageServiceAudit.md) for the complete installed inventory.

## Understand editing feedback

**Complete** in the status bar (Control-Space) is connected for PL/0, Pascal and
Markdown. Suggestions apply through the normal editor edit/undo path. A supported
service may have no suggestions at the current position. The result identifies
the selected language; a lookup failure is reported differently from an empty
result. Editing the source or changing language closes stale result popovers.

**Go to Definition** serves supported references in PL/0, Pascal, Markdown and
LaTeX. It distinguishes no definition, lookup failure and a target that cannot
be opened by this document's native navigation path. LaTeX project navigation can
open included files and bibliography targets. A standalone kit/LSP API is not a
promise that every native client can open every target URI.

**Problems** below the source is the common diagnostic surface. Its location
controls reveal source ranges. Supported repairs appear as explicit actions;
dimmed `insert …` hints are virtual annotations and never become stored source
until a repair is accepted. No repair is promised for every error. If analysis
fails, Problems reports that failure and provides Retry instead of displaying
an endless checking message or claiming the source is valid. The status bar
shows **Check failed** instead of “0 problems” when analysis fails. Language queries
require analysis for the current revision.

Each problem uses a Rust-style layout: severity and message, a clickable
`--> filename:line:column`, then numbered source excerpts and a colored range
underline. Missing tokens have a `^` at their insertion position, including an
empty final line. Provider-supplied expected items appear below the excerpt;
repair buttons retain the same revision checks and undo behavior.

Excerpts use the document's existing line index and bounded buffer slices.
Long ranges show their first two and final lines with an omission marker;
long lines are clipped around the range with ellipses. Horizontal scrolling
keeps code and underlines together. Tabs expand for display, and underlines
measure the actual source glyphs rather than treating UTF-16 offsets as visual
columns. This is common editor presentation for every provider and PL/0 build
diagnostics; no language-specific renderer or parser cache is added.

`DiagnosticSourceExcerptTests` covers UTF-16 spans, tabs, insertion positions,
line endings, multiline omissions, bounded long-line excerpts and range
clamping. The full editor suite passes 459 tests with this presentation.

Hover, Find References and Rename currently have no dedicated native commands.
A kit or standalone language server can expose those APIs independently. Their
absence is shown in Language Services, rather than inferred from `.semantics`.

## Responsibilities and optional services

Pascal's ordinary completion uses grammar expectations at the caret's word
replacement boundary: for example, `of` after array bounds and `then` after an
`if` condition. Visible symbols are offered where an identifier is allowed;
member access still uses receiver-aware completion. Earlier invalid syntax can
leave no suggestions. This is not type/arity checking, and the editor contains
no Pascal syntax rules.

ModEdit now requires published Pascal-LanguageKit 0.10.14, which requires
Earley-Parser 0.10.9. Its normal dependency graph includes the declaration-order
and continuation fixes; no local overrides are required. Ordinary grammar-context
completion and positive record-field navigation work after complete diagnosed
sections. Snapshot-owned parser evidence supplies the query view; only islands
wholly before the caret are included. Array and pointer member completion uses
the existing receiver policy. Queries inside a section or beyond unresolved
syntax remain conservative. Unknown-field diagnostics are suppressed while this
declaration-order continuation is active and return after correction.

`PascalAutomaticAnalysisTests.declarationOrderCorrectionRestoresTheOrdinaryAuthoringLoop`
exercises actual window opening and paste, focused Problems, field completion and
navigation, declaration-order correction, restoration of semantic diagnostics,
and completion-based field repair. It never requests a diagnostic refresh or
opens an inspector. The manual fixture is
[`DeclarationOrder.pas`](../Examples/PascalTrial/DeclarationOrder.pas).
Recognition and source mapping remain owned by the published language kit and
parser. This adoption adds no runtime implementation code.

The same public releases include `string[50]`, formatted arguments such as
`writeln(value:0:2)`, and case `else` branches. Problems reports misplaced
sections at their original ranges; no relocation repair or acceptance is
implied. The native CST inspector stays explicitly partial for continued
syntax. An unfinished section stops continuation, and the first subsequent
syntax error is reported without broad repair search. Continuation charts
are rebuilt per analysis; incremental chart reuse is not claimed on this path.

The build report from `scripts/make-app.sh` lists public pins and any local
overrides separately. A local edit is not a public package release.

A language kit supplies language knowledge and source-ranged results. A consumer
connects the services it actually uses. Neither distribution as a bundled provider
nor an external package makes every service mandatory.

| Owner | Responsibility |
| --- | --- |
| Grammar / GrammarTokenizer / Lexer | Grammar definitions, lexical definitions and shared tokenization/restart mechanisms |
| Parser ecosystem / Incremental-Parsing | Recognition, parser-owned trees and source mapping, recovery machinery, contracts and execution evidence |
| Language kit | Its language profile, grammar roles, scope/type policy, token classification, diagnostics and supported queries |
| Language-Tooling | Session/workspace contracts and shared transport facilities |
| Compiler | Compiler/IR facilities consumed by language implementations that offer compilation |
| ModEdit adapter | File presentation, native command connections, renderers and explanatory scope text |
| ModEdit UI | Focus, selection, source edits, undo, Problems, previews, inspectors and user-facing feedback |

Parser packages must not depend on ModEdit. A kit must not implement a second
lexer, receiver parser or source coordinate system to satisfy an editor feature.
A renderer or compiler may remain a separate package connected by a provider.

The shared descriptor advertises broad families such as diagnostics, recovery,
formatting, preview and semantics. `.semantics` does not guarantee every query.
Optional session methods can be unsupported. The native `EditorLanguageProvider`
therefore opts into completion and definition separately; its defaults are
unavailable. Other editor facilities read the corresponding shared capability
or existing host gate. The summary and command tooltips read those same gates.

The scope text in `EditorLanguageServices` documents the shipped native profiles;
it is presentation metadata, not an executable grammar or semantic policy. New
adapters get a conservative generic description until their profile is documented.
When a profile or command connection changes, update the scope text, checked
matrix and behavioral tests together. The summary must never start a parser just
to answer whether a command exists.

## Worked example: Pascal

Start at [PascalFormat.swift](../Sources/ModEditAppKit/Formats/PascalFormat.swift).
It owns file presentation, delegates session creation to `PascalProvider`, and
opts into native completion and definition. It contains no Pascal recognition or
record-resolution policy. The kit owns those rules and their tests.

The current profile places declarations before `begin`; inline `var` declarations
are unsupported. Its known fixed-record fields can be followed through explicit
array/pointer selectors. Member completion shares the same receiver policy as
navigation. Unknown-field diagnostics are deliberately restricted to clean,
unambiguous syntax without uncertain declarations; this is not a general type
checker. See [the architectural trial](PascalArchitectureTrial.md).

Try this loop with Pascal selected:

1. Open `Examples/PascalTrial/TypedAccess.pas`.
2. Change a `Value` selector to `Missing`, retaining valid syntax.
3. Inspect the unknown-field problem and its original source range.
4. Select `Missing`, invoke Complete and choose `Value`.
5. Verify that the problem clears, then save and reopen the file.

Pascal now has a [read-only native CST/forest inspector](PascalCSTInspector.md).
It still has no formatter or build/run workflow. The Services summary distinguishes
these facilities. Opening inspection never changes Pascal to PL/0. Completion and
navigation can remain useful during supported syntax recovery even when the
negative semantic diagnostic is suppressed.

## Validate a provider change

- Declare only the services the adapter actually forwards.
- Exercise at least one real result for every exposed query, as well as empty,
  unsupported and failed requests. An empty result is not proof of support.
- Test source ranges, accepted edits/undo and stale responses where applicable.
- Match the current source revision before presenting or applying a result.
- Preserve the language selection when opening any presentation tool.
- Update `Release/EditorCapabilities.json`; regenerate its documentation with
  `python3 scripts/editor-capabilities.py` and run its `--check` mode.
- Run the relevant behavioral tests and capability checks. Tests of advertised
  flags complement, rather than replace, tests through actual editor commands.

This increment adds presentation and feedback, not new Pascal grammar, native
hover/reference/rename commands or automatic LSP adoption. The iPad client retains
its separately documented, narrower service surface.


## Validation and adoption

The automatic Pascal window suite covers opening/paste, current-revision
Problems, declaration-order correction, completion-based field repair and
save/reopen. The recovery-window suite covers linked fixes, ghost placement,
source preservation, apply/undo, continued navigation and stale-action rejection.
Capability documentation is checked against all 13 installed providers.

ModEdit adopts public Pascal 0.10.14 and Earley 0.10.9. The missing-colon and
missing-`of` facilities are included. Only the Earley 0.10.10 responsiveness
candidate is overridden during development; public pins remain on released
packages. No native recognition or repair
code is added to ModEdit. See the [current architectural verdict](PascalArchitectureTrial.md)
for the bounded campaign, maintenance review and remaining responsiveness limit.

The closing validation also corrected a race-sensitive LaTeX read-metrics test:
a final cached reconciliation may report no reads after the changed source has
already been loaded. Updated-source and definition checks remain, and the last
pass must exclude unrelated reads. No LaTeX runtime behavior was changed.

Final validation passes all 119 Pascal kit tests and 466 editor tests, plus the
optimized eight-case campaign/provider trace and normal app/resource build.
For the earlier closing run, only the Pascal candidate was overridden. The
current responsiveness run overrides only Earley and uses public Pascal 0.10.14.
ModEdit remains uncommitted and unpushed.


## Recovery responsiveness

The shared Earley candidate caches immutable production hashes in native chart
items and captures the original recovery chart without a duplicate recognition
pass. Its measured missing-final-`end` edited-analysis median is about 0.44 s,
versus 0.58 s in the unchanged baseline run. Repair order, the selected script,
source mapping and the 1,939-state count remain unchanged. The
[measurement record](../../Pascal-LanguageKit/Docs/Measurements/RecoveryResponsiveness.md)
gives build configuration, repeat observations and limits. This is kit-analysis
time, not a complete native editing-loop or response-time guarantee.

There is no new ModEdit or Pascal production implementation. Only Earley
0.10.10 needs publication for standalone adoption of this optimization.

Responsiveness validation: all 89 Earley, 119 Pascal and 466 editor tests pass.
The three repeated optimized campaigns also pass all edited/fresh, repair and
provider checks. ModEdit remains uncommitted and unpushed.
The normal app build and packaged-resource verification also pass with the
engine override explicitly reported.
