# Historical Pascal editor trial increments

These measurements describe their original steps and versions. Start with the
[current trial overview](PascalArchitectureTrial.md) for the present verdict.

# Pascal: architectural and maintenance trial

For the current shipped services and release requirements, see
[Language services](LanguageServices.md#responsibilities-and-optional-services).
The [declaration-order exercise](../Examples/PascalTrial/README.md#declaration-order-correction-loop)
covers automatic analysis, continued queries, correction, field repair and
save/reopen against the published packages. The gates below record earlier
measurements and their limitations at the time of each trial.

## Purpose and gates

The question is whether an author can evolve a useful language kit without
writing another scanner/parser/editor subsystem. This first trial evaluates the
existing compact Pascal core, not full ISO Pascal or a Pascal compiler.

Its bounded workflow is source editing, grammar-derived highlighting and
completion, scoped definition/reference/hover queries, diagnostics, concrete
repair application with undo/stale-action rejection, and save/reopen. The
[example](../Examples/PascalTrial/README.md) makes the workflow reviewable.

## What changed

ModEdit adds one 38-line format/provider adapter, a registry entry, file-type
metadata and a dependency. It has no Pascal grammar, regex scanner, recovery
terminal table, parser implementation, semantic index or document subclass.
Identity, display name and extensions come from the kit descriptor. The existing
editor consumes ordinary provider analysis and uses its normal edit/undo/save
paths. No Pascal branch was added to EditorModel.

The trial exposed two real maintenance defects in the kit:

- Recovery candidates contained `RPAREN`/`RBRACKET`, while the grammar defines
  `RIGHT_PAREN`/`RIGHT_BRACKET`. Candidates now resolve Pascal's repair preference
  by literal spelling in the compiled grammar, including insensitive keywords.
- The provider published unlinked token-index repairs. Native generalized
  recovery indexes refer to an evolving repaired stream, so looking them up in
  the original tokens can produce incorrect offsets. The kit now uses the
  engine's original-source diagnostic ranges, links each repair to its issue,
  and supplies concrete source text through the existing replacement contract.
  Keyword spacing belongs to the kit. The editor only adds a generic Insert
  label for zero-width replacements; it gains no Pascal-specific fix logic.

The editor trial also exposed a host assumption: ghost insertions only used
concrete repair text for a hard-coded subset of providers, and ignored
zero-width replacements. Ghosts now use the same actionable text as the
Problems pane for every provider. The cross-format window test covers applying
the fix, undo and rejecting stale actions, including Pascal with a non-BMP
character before the repair. The visualization type still has the legacy name
`PL0EditorVisualization`; renaming/extracting that generic presentation code is
separate naming debt, not a reason for Pascal-specific behavior.

These changes stay in Pascal-LanguageKit and existing contracts. No shared
parser/tooling API or package was introduced for this trial.

## Grammar maintenance exercise

Empty formal and actual parameter lists are now bundled in Pascal-LanguageKit
(since 0.10.6). `PascalAuthoringTrialTests.bundledEmptyParameterListsReuseProviderQueries`
checks recognition, navigation and completion through the ordinary provider API;
`PascalEmptyParameterListTests` covers compatibility, malformed separators,
applicable repairs and incremental/fresh binding equivalence. The extension
required grammar changes only, with no runtime Swift implementation changes.
Other tests rename a terminal, alter a
keyword's authored spelling, and replay literal repairs without token-name
knowledge. This exercises Grammar's real combined grammar reader, Lexer's real
scanner and the shared Earley engine; it does not install a second pipeline.

### Automatic analysis on opening and paste

`PascalAutomaticAnalysisTests` hosts the real editor window rather than calling
the diagnostic refresh method. It opens clean and broken `.pas` files from disk
using extension-based format detection, then exercises AppKit's plain-text paste
reader with a private clipboard. Replacing a valid program with a broken one
must populate Problems; replacing it with valid source must clear those issues
at the current revision. Neither an inspector nor a parser command is required.

The existing `EditorRootView` task schedules analysis on first display and on
language/revision changes, with a 120 ms debounce. `EditorModel` retains the
document's tooling session, reuses an unchanged snapshot's analysis and supplies
source changes on later updates. No additional Pascal cache or scheduling layer
is needed. Problems visibility remains a user choice; a collapsed pane does not
disable analysis. These tests cover automatic delivery of diagnostics, not the
planned richer diagnostic presentation or full Pascal dialect support.

Validation: the focused automatic-analysis suite and the full 451-test editor
suite pass. Run `swift test --filter PascalAutomaticAnalysisTests` for the
focused check. Its bounded wait allows other window tests to share the main
actor; it is not a typing-latency measurement.

## Code budget and remaining risks

The pre-trial language target contains 1,330 Swift lines plus a 177-line grammar.
After the recovery correction it contains 1,384 Swift lines. Those are physical
lines, including comments and public value types, not a productivity score.
The editor adapter is small; the kit is not grammar-only. Its lexer/token-stream
and artifact adapters are still substantial and should remain visible in review.

The 191-line declaration index walks grammar-derived tokens. That is language
policy, but it is also the main scaling risk: record fields, enumeration members,
predefined environments and richer type rules must not grow into a competing
syntax parser. Before expanding this part, test one concrete semantic feature
against the shared syntax/forest facilities. Do not add a Pascal-owned CST/cache
framework merely to keep the trial moving.

Other explicit limits: unresolved names and types are not checked; there is no
formatter, compiler, execution, rename implementation or Pascal iPad adoption.
Invalid input uses bounded clean generalized recovery; semantic reuse metrics
report stable identities, not avoided semantic computation. A package-resource
grammar edit requires rebuild/relaunch; this trial does not claim live Pascal
grammar hot reload in ModEdit.

Verdict scope: the syntax/provider/editor reuse gate can be evaluated here. This
is not a blanket maintenance pass for a full Pascal implementation, and still
less a claim about C/C++. Review the next meaningful semantic addition before
making that decision.

## Validation and next decision

The candidate passes all 25 Pascal kit tests and all 427 ModEdit tests, including
the native-window repair/undo/stale-action matrix. Core-boundary checks,
capability documentation and the application file-type plist also pass.

The first syntax/provider/editor gate passes for the compact core. The next
bounded trial should add one useful semantic feature, such as record-field
navigation, with a before/after code budget. Stop and reconsider the projection
if that requires another token-pattern parser or language-owned infrastructure.
Do not equate more accepted grammar productions with a maintainable semantic
implementation.

## DOT ownership feedback

The review confirms that generic route interpretation is repeated across the
native view and export backends. Current ModEdit core files include
DOTPreviewLayout (114 lines), DOTSVG (143) and DOTPDF (259); Swift-Layout already
owns route/arrowhead geometry and a generic native visualization. Distinct SVG,
PDF and native drawing backends are necessary; duplicated routing decisions and
editor-owned reusable exporters are not.

Recommended extraction boundaries:

| Owner | Responsibility |
| --- | --- |
| Swift-Layout, optional rendering product | Canonical route segments and generic SVG/PDF serialization of laid-out geometry; reusable styles/page geometry inputs |
| DOT-LanguageKit, optional diagram adapter | DOT attributes/labels and source-to-graph identity mapping; parsing stays usable without native UI/rendering dependencies |
| ModEdit | Preview lifetime, cancellation/budgets, selection/reveal, theme, HTML-page wrapping, export dialog and app metadata |

Keep exporters independent of ModEdit's PreviewPage, branded PDF metadata and
hard-coded editor limits. Existing Swift-Layout visualization uses reference-type
domain nodes, whereas DOTGraph nodes are values; extraction needs an explicit
adapter rather than moving that mismatch into every consumer. This is a separate
reviewable cleanup, not an extra infrastructure dependency for Pascal. No DOT
rendering behavior or exporter ownership was changed in this increment.

## Second gate: record-field navigation

The record trial adds **172 net runtime Swift lines**, including comments:

| Runtime change | Physical lines |
| --- | ---: |
| New `PascalRecordProjection` | 162 |
| Existing parser/session wiring | +5 net |
| Existing semantic model and analyzer | +4 net |
| Provider field classification | +1 |
| ModEdit production code | 0 |
| Bundled grammar and lexical rules | 0 |

The Pascal runtime target grows from 1,384 to 1,556 lines (about 12%). The
191-line token-walking declaration index is unchanged. This is language-specific
semantic code, even though its small forest reader is language-neutral in
behavior; it is not fair to call the addition grammar-only or hide those lines
in another package. No shared package or new public tooling contract is needed.
Separately, validation adds a 167-line kit test file and a 21-line editor
integration test, plus the manual example and documentation. One older scope
test now filters field symbols when asserting ordinary declarations.

The important boundary is ownership: Earley identifies record sections, types,
identifier lists and selectors in its existing portable forest. The projection
assigns field symbols to record identities, follows lexical type aliases with
a cycle guard, and binds each selector using its receiver's type. Shared
`ToolingSemanticIndex` supplies definition, references and hover unchanged.
The editor adapter and its commands are unchanged. A dialect test alters the
record-section separator in the grammar alone and retains field navigation;
there is no matching punctuation parser to update.

Supported cases are fixed fields, grouped field declarations, named aliases,
inline/nested records, case-insensitive field names and record-typed value or
`var` parameters. Identically named fields in different records remain separate;
alias resolution uses the declaration's lexical environment, not the caller's.
The example is `Examples/PascalTrial/Records.pas`.

Limits remain explicit: variant arms, `with`, array/pointer traversal, function
result types and member completion are not modeled. Unknown/cyclic types,
ambiguous projection boundaries and duplicate matching field names produce no
field target. An error clears field bindings because a recovered forest's token
indices do not map directly to the original source; this is safe but reduces
navigation availability while typing. Ordinary scoped tooling and repairs
continue. Adding a tolerant field fallback by scanning tokens would undermine
this trial and is deliberately avoided.

Maintenance verdict: the bounded feature fits one commented projection without
growing the declaration walker or editor. It is promising, not proof that the
whole Pascal semantic model will scale. Stable semantic grammar-rule names are
now an explicit dependency. Before richer type semantics, assess whether the
shared parser should expose reusable source-mapped syntax queries, especially
for recovery, rather than adding more ad hoc type/selector branches here.

Validation for this second gate: all 33 Pascal kit tests and all 428 ModEdit
tests pass against the staged kit, including the existing editor recovery
matrix. The new tests cover scoped aliases, shared-name separation, nested
records, typed parameters, UTF-16 relocation, incremental-versus-fresh binding
results, unsupported selectors, stale-binding removal and a grammar-only field
syntax change. Core-boundary and capability-documentation checks also pass.
Pascal-LanguageKit 0.10.0 is published at `c8a3bf3`. ModEdit's manifest and
ecosystem snapshot now request that public release. The temporary editable
dependency is removed. All 428 editor tests also pass with the published release
and no local overrides; other dependency pins are unchanged.

## Third gate: field navigation through recovery

Recovery now retains the existing record projection when Earley's bounded
search succeeds. `Parser.ParseRecoverySourceMap` owns replay of evolving repair
indices, maps surviving repaired tokens to original token identities, and
supplies source/index envelopes for forest nodes. Synthetic tokens have source
anchors but no original identity. Earley uses the same map for retry token
ranges and diagnostics, instead of maintaining separate replay coordinates.

Pascal maps field names, type annotations, receivers and record extents through
that shared evidence. A missing record END exposed a second issue: the tolerant
scope walk could swallow later variables. Ten lines now let grammar-derived
mapped declaration boundaries stop that existing walk. No alternate declaration
parser, source scanner, synthetic-name table or stale-tree fallback was added.
Field selector structure also comes from grammar children, including when its
separator was synthesized by recovery.

| Runtime cost of this increment | Net physical Swift lines, including comments |
| --- | ---: |
| Shared Parser source map | +88 |
| Earley integration (replaces its previous replay loop) | +4 |
| Pascal record projection | +24 |
| Pascal parser/analyzer wiring | +14 |
| Pascal declaration-walk bounds | +10 |
| ModEdit production code | 0 |

The Pascal runtime target grows **1,556 → 1,604 lines (+48, about 3%)**. The
mapping cost is shared infrastructure, not disguised Pascal-specific code.
Tests and documentation are separate from these runtime counts. No grammar or
lexical rules change. Parser, Earley and Pascal need compatible patch releases
for public standalone adoption. They are published as Parser **0.12.2**
(`3236fad`), Earley-Parser **0.10.3** (`6303a37`), and Pascal-LanguageKit
**0.10.1** (`30e54c4`). ModEdit's manifest and ecosystem snapshot request these
public versions. The staged test graph used temporary edits during development.

Remaining limits: the existing two-edit/2,000-state budget is unchanged. A
lexical failure, exhausted/rejected recovery or unsupported/ambiguous semantic
shape gives no field target. Bindings describe the chosen repair, not a promise
of the author's intent. Known receiver bindings are still required; this does
not replace the remaining token-walking ordinary scope index with a full
Pascal semantic model. Before broadening that index, favor grammar-derived
structure over more token-pattern rules.

Candidate validation: all 42 Parser tests pass in an isolated package with
public dependencies (the existing local Grammar test override was preserved);
all 68 Earley tests, 36 Pascal tests and 429 editor tests pass in the staged
integration graph. Coverage includes shifted repair indices, synthetic-only
extents, resumed-search source relocation, missing record END/field colon/EOF,
extra tokens, break–repair–Unicode edit sequences and stale-target removal.
The existing editor Go to Definition command is exercised with visible syntax
problems. Core-boundary and capability-documentation checks pass as well.

Public adoption verification: all 68 Earley tests pass with published Parser
0.12.2, all 36 Pascal tests pass with published Parser 0.12.2 and Earley 0.10.3,
and all 429 ModEdit tests pass with the three public patch releases and no local
overrides. Only the Parser, Earley and Pascal dependency pins changed. ModEdit's
implementation, examples, documentation and dependency updates remain local,
uncommitted and unpushed.

## Step 1: authoring-surface consolidation

The reusable roadmap now has one home in the coordinated workspace:
`Incremental-Parsing/Docs/LanguageKitAuthoringGuide.md`, linked near the top of
that project's README. It covers ownership, the six maintenance gates, optional
branches for different language capabilities, source-mapped recovery, validation
and an independent-author decision. Pascal is a worked example, not a required
parser/template for every typed language.

Pascal-LanguageKit's README now leads to `Docs/Authoring.md`. That guide gives a
reading order, a change-to-file map, before/after counts for all eight runtime
files, evidence-backed consolidation candidates and explicit compatibility and
recovery limits. Syntax changes ordinarily start in `Pascal.grammar`; semantics
remain language policy over grammar-owned structure.

Local consolidation removes **74 net Pascal runtime lines (1,604 → 1,530)**,
including comments. Cold and incremental lexing now share the existing Lexer
facade and typed projection; editor and semantic-token APIs share classification
and Language-Tooling's existing provider encoder; live and recovery parsers use
one lowered grammar configuration. No shared runtime code, parser algorithm or
new framework is added, and no ModEdit production code changes.

The existing Language-Tooling **0.10.7** provider encoder is now the accurate
Pascal dependency minimum. It also fixes Pascal semantic tokens dropping
multiline comments; a CRLF/Unicode regression verifies per-line tokens. Public
token/artifact types and fingerprints remain intact. The 201-line declaration
walk and 186-line record projection are unchanged; ordinary scope migration is
still Step 2 and the main unresolved maintenance concern.

These implementation changes are staged in Pascal for review. ModEdit keeps its
normal published Pascal **0.10.1** pin; a future Pascal patch can carry the
consolidation without another shared-package release. ModEdit documentation
changes remain uncommitted and unpushed.

Validation: all **38 Pascal tests** pass with public dependencies, including the
new CRLF/Unicode semantic-token regression and alternating custom-grammar
clean/recovery/rejected requests. All **5 existing Pascal editor trial tests**
pass against the staged kit, including the parameterized syntax-error navigation
checks. The temporary editor override was removed; its public dependency lock
is byte-for-byte unchanged. Core-boundary, capability-documentation and local
link checks pass. No new package versions were published in this review.

## Step 2: grammar-driven ordinary declarations and scopes

The ordinary token recognizer has been removed. Eleven explicit grammar roles
factor existing introductions, declaration/parameter names and excluded
field/enum/program-file names without changing the accepted language profile. Scope/type/variable/constant
projection consumes these roles and complete routine bodies from native forests.

Unfinished source uses selected completed grammar islands from Earley's new
`availableSyntax(stream:rules:)` API. That API shares the ordinary recognizer and
SPPF extractor, stops at the first unexpected token or EOF, and never claims
whole-document acceptance. Provisional routine scopes extend to EOF; complete
bodies give exact boundaries, including a recovered routine END. Higher-order
signature closure requires an enclosing completed parameter-list witness so
short optional-prefix alternatives cannot leak inner parameter names.

Ordinary declarations before a lexer error also use a grammar-recognized prefix;
no declarations are scanned from the unrecognized suffix. Record navigation
still requires accepted or successfully recovered full syntax. Ordinary reference
read/write/call classification remains language policy; this is not a full Pascal
type checker or incremental semantic-computation implementation.

| Step 2 scope work | Before (Step 1 candidate) | After |
| --- | ---: | ---: |
| Ordinary declarations/scopes | 201 | 128 |
| Record projection | 186 | 138 |
| Shared kit syntax access | 0 | 60 |
| Parser/session wiring | 311 | 326 |
| Semantic model/analyzer | 184 | 176 |
| Whole Pascal runtime | 1,530 | 1,476 |

Counts include comments and every new runtime file. Pascal shrinks by **54 net
lines**; Earley's shared fragment API adds **15 net lines**, for **39 fewer lines**
across those two runtimes. The grammar resource grows by eleven named-role lines.
The earlier Step 1 consolidation remains part of the local Pascal candidate.
No second declaration parser, new framework or shared repository was introduced.

### First-line recovery-hint presentation

The reported `:=`/`.` marks are consistent with bare recovery insertion glyphs.
The previous layout raised source baselines to reserve a lane above real text,
which could make the first source line look like row two. Hints now have an
explicit `insert …` label and occupy a lane below the source. Source baselines
stay unchanged, and gutter numbers use the source height rather than the virtual
callout height. Drawing uses TextKit document geometry for real/offscreen/EOF
positions, replacing the screen-coordinate IME caret rectangle conversion.
Hints inside folded source are suppressed rather than painted at collapsed
zero-height fragments.
Text storage, saved source and undo remain untouched. The user's exact document
was not supplied, so this is a verified presentation-path correction rather than
a claim that its source file was inspected.

This separate UI fix changes three AppKit presentation files (+37 net runtime
lines), with no Pascal-specific navigation branch. Regression checks cover the
unchanged first-source baseline, offscreen/trailing-newline EOF hints, source
integrity, undo and existing cross-format repair behavior.

The standalone releases are published: Earley **0.10.4** (`9785d49`) and Pascal
**0.10.2** (`b70c787`). ModEdit's manifest and ecosystem snapshot request these
public releases. Its changes remain uncommitted and unpushed.

Validation for Step 2: all **49 Pascal tests**, **70 Earley tests**, and **430
editor tests** pass against the staged packages. The final folded-hint guard is
also covered by the **11 visualization tests**, including first-baseline,
offscreen EOF, folded-source suppression and storage/undo checks. New scope
cases cover terminal renaming, provisional declaration/parameter names,
record/enum/file-name exclusions, incomplete nested/higher-order signatures,
lexical-error prefixes, repaired routine closure and source-order duplicates.
Core-boundary, capability-documentation, local-link and whitespace checks pass.
No Step 2 changes have been committed or pushed by the agent. The earlier Step 1
documentation commit (`453fe02`) was observed during this work and is preserved.

Public release verification: all **49 Pascal tests** pass with published Earley
**0.10.4**, and all **430 ModEdit tests** pass with published Pascal **0.10.2**
and Earley **0.10.4**. ModEdit has no editable dependencies; only those two pins
changed. Its manifest, ecosystem snapshot, source presentation fixes, tests and
documentation remain unstaged, uncommitted and unpushed.

## Step 3: array and pointer receiver navigation

The existing Pascal projection now carries array element/dimension and lazy
pointer target shapes through authored selector roles. It supports
`items[i].Value`, `node^.Value`, grouped/successive multidimensional access,
nested arrays, array/pointer mixtures, record-typed parameters and recursive
record pointers. Lookup remains at the type annotation's lexical scope. Unknown
or cyclic aliases, wrong selectors and invalid indexing arity give no field
target; there is no implicit dereference or ordinary-name fallback.

Maintenance cost: **34 net runtime Swift lines**, including comments, in one
existing projection file (138 → 172). The whole kit grows **1,476 → 1,510** lines.
One grammar line is added by naming `index_selector`, `field_selector` and
`dereference_selector`; accepted syntax and lexical rules are unchanged. Shared
runtime and ModEdit production code both grow by **zero lines**. This is a
bounded type-shape extension, not a new type-checker or parser infrastructure.

`TypedAccess.pas` is the reviewable editor example. Kit tests cover definition,
hover, references, classification, aliases/shadowing, recursive targets, nested
and multidimensional arrays, mixed chains, invalid selector kinds/arity,
source-mapped repairs, terminal renaming and incremental/fresh rebinding through
type and Unicode changes. The editor test uses the existing Go to Definition
command for all four primary access forms.

Limits remain explicit: index types/values/bounds, nil/initialization/runtime
pointer safety, member completion, `with`, variants and function-result receivers
are not implemented. The recovery budget is unchanged. A missing `]` or final
period can retain a mapped field target when the existing bounded search succeeds.
Pascal 0.10.3 is published at `d7ec9a9`; no shared package release is required
for this increment. ModEdit's manifest and ecosystem snapshot request that
public release. Its changes remain uncommitted and unpushed.

Validation: all **55 Pascal tests** and **431 editor tests** pass against the
staged kit. The native editor test exercises Go to Definition without any new
production editor code. Six new kit test functions cover the typed-access
matrix; their 156 lines are separate from runtime cost. Core-boundary,
capability-documentation and whitespace checks pass. Pascal **0.10.3** publishes this tested candidate; the existing shared releases
already provide every required API. ModEdit's changes remain local and
uncommitted.

Public adoption verification: all **431 editor tests** pass with published
Pascal **0.10.3** (`d7ec9a9`) and no local overrides. Only the Pascal dependency
pin changed. ModEdit's manifest, lock, ecosystem snapshot, example, integration
test and documentation changes remain unstaged, uncommitted and unpushed.


## Step 4 — Receiver-aware member completion

Pascal field suggestions now reuse `PascalRecordProjection`'s receiver-shape
policy. A native Earley prefix forest supplies completed declaration, type and
variable roles through the authored dot, including when the next field name is
missing or partially typed. Arrays consume authored index dimensions; pointers
require explicit dereference; aliases resolve at their declaration scope.
Unknown or unsupported receivers produce an empty member list, without leaking
keywords or unrelated lexical symbols.

The editor retains its existing completion command, prefix filtering and edit
application. No Pascal-specific production code was added to ModEdit. The kit
adds 54 runtime Swift lines (1,510 → 1,564), including comments, across its
existing projection, parser/session and provider files. No grammar, shared API
or new runtime file is required.

This query performs a fresh native prefix recognition on explicit completion
requests. It does not claim incremental completion computation, mutate the live
chart, or repair the document. Earlier syntax errors can prevent a receiver
witness; a full type checker, implicit dereference, variants, `with` and
function-result receivers remain outside the trial.


Validation: all 64 Pascal kit tests and 432 ModEdit tests pass. Coverage includes
receiver-only suggestions, invalid selector kinds/ranks, incomplete selectors,
parameter and alias scope, UTF-16 relocation, and live type changes matching a
fresh session. Native editor tests invoke completion, select a field and apply
it through the unchanged command for both array and pointer receivers. The old
lexical-only expectation at a member selector was updated, while retaining the
check that record fields do not leak into ordinary lexical completion.

Pascal-LanguageKit 0.10.4 is published at `975705e5d73762d1503dd99aa15b98fd90f2ae83`.
ModEdit consumes the public release through its normal dependency; the temporary
SwiftPM edit has been removed. ModEdit remains uncommitted and unpushed.


## Step 5 — Narrow semantic diagnostics

The trial adds one check: an unknown explicit member of a known fixed record,
such as `items[i].Missing` or `node^.Missing`. It reuses the navigation and
completion receiver policy. One error points to the original identifier; later
links in an unknown chain do not generate a cascade. No spelling guess or
semantic repair is invented. ModEdit's existing Problems pane consumes it, and
selecting the name allows ordinary member completion to replace it.

Negative evidence is restricted to clean, unambiguous accepted syntax without
duplicate ordinary declarations. Recovery suppresses this new check, while
navigation keeps its existing source-mapped behavior. Variant-bearing records
and unresolved/unsupported receiver shapes remain silent. A syntax ambiguity
anywhere in the native forest currently suppresses the check for the document;
this deliberately favors missing a diagnostic over issuing an uncertain error.

The kit grows 1,564 → 1,579 runtime Swift lines: **15 added lines**, including
comments, plus one existing diagnostic aggregation expression updated. No new
runtime files, grammar rules, shared APIs or ModEdit production code are needed.
The feature remains a small language-policy extension, not a new type-checking
framework. It does not validate assignment compatibility, index bounds/types,
pointer safety, variant arms, `with`, or function-result receivers.

Pascal-LanguageKit 0.10.5 is published at
`83880a5903b6ecf8173c33adab7ed65fba67ba6c`. ModEdit consumes the public release
through its normal dependency; the temporary SwiftPM edit is removed. ModEdit
remains uncommitted and unpushed.


Validation: the full 72-test Pascal suite passes; the 9-test diagnostic suite
also passes after adding the real dangling-else ambiguity case (73 distinct
Pascal tests overall). All 433 ModEdit tests pass against the local candidate,
including the Problems → select misspelling → member completion → cleared
problem workflow. Type/field repair and UTF-16 relocation match fresh analyses;
existing recovery navigation remains available. Other dependency pins are
unchanged. Implementation validation made no commits or pushes; the later
approved release publishes the kit while ModEdit stays uncommitted and unpushed.

The implementation is published as Pascal-LanguageKit 0.10.5.
The maintenance verdict for this narrow check
is positive: it extends one existing policy rather than introducing another
semantic engine. An independent author review remains the next architectural
gate before expanding into general Pascal type checking.


Public-release verification: all 433 ModEdit tests pass with published Pascal
0.10.5, no editable package overrides, and all other dependency pins unchanged.
The release commit is `83880a5903b6ecf8173c33adab7ed65fba67ba6c`.
ModEdit remains uncommitted and unpushed.


## Inspector language isolation

The Parser Inspector toolbar previously acted as a PL/0 launcher for formats
without an inspector, including Pascal. Clicking it silently selected PL/0 and
could display assignment/period repair ghosts and a PL/0 CST for Pascal source.
Inspection now preserves the selected language. The toolbar is disabled where
there is no matching inspector, with a model-level guard for stale actions.
Pascal's provider still supplies diagnostics, completion and navigation; a
Pascal CST inspector is not yet available.

The current compact Pascal grammar places ordinary `var` declarations before
`begin`. `program Test; var i: Integer; begin end.` is accepted; an inline
`var` inside the body remains outside this profile and is handled as Pascal
syntax trouble. This fix changes the editor action, not the Pascal dialect or
parser packages. Native toolbar and provider regression tests cover the report.


Validation: all 435 ModEdit tests pass, including actual toolbar validation and
stale-action dispatch for Pascal/JSON/plain text, supported inspector toggles,
and both Pascal declaration placements. No parser packages or dependency pins
changed. ModEdit remains uncommitted and unpushed.


## Empty routine parameter-list adoption

Pascal-LanguageKit 0.10.6 is published at
`653a4fdb7f86a53e8847a20f6409a13370e816f0`. It retains the reviewed empty
formal-list helper and supports empty procedure/function call lists while
preserving legacy bare forms. The extension requires no runtime Swift changes
in the kit: its implementation remains 1,579 lines. All 78 kit tests pass,
including permanent recovery, navigation, conformance and incremental/fresh
regressions. Argument-count and type checking remain outside this extension.

ModEdit's normal public dependency now requests 0.10.6. No editor adapter changes
are needed to consume the grammar extension. ModEdit remains uncommitted and
unpushed.


Public dependency verification: ModEdit resolves 0.10.6 at the release commit,
with no editable overrides and all other package pins unchanged. All 444 editor
tests pass on the full recheck. The initial run hit one existing file-change-feed
empty-batch assertion; all four feed tests passed independently, and the full
suite then passed without source changes. ModEdit remains uncommitted and unpushed.


## Read-only native CST inspection

Pascal now opts into ModEdit's inspector without changing the selected language.
The [inspector guide](PascalCSTInspector.md) documents its parser-owned structure,
source mapping, recovery/partial/ambiguity labels and display bounds. Clickable
locations select source only; there is no second parser, lexer, repair UI or
Pascal-specific tree projection in ModEdit.

The generic projection lives in Parser (114 lines including its protocol/DTO).
Pascal adds 26 runtime lines for the cached query and generated-rule metadata,
increasing its runtime
from 1,579 to 1,605 lines. The same document session supplies diagnostics,
navigation and inspection. A small generic editor bridge preserves that session
identity; other language kits can use the same optional Parser protocol.

Parser, Pascal and editor suites pass 46, 82 and 449 tests respectively.
Parser 0.12.3 (`817a198`) and Pascal-LanguageKit 0.10.7 (`ba0be8b`) are now
published. ModEdit uses their public requirements, with temporary local edits
removed. ModEdit remains uncommitted and unpushed.


Standalone public-graph verification passes all 449 ModEdit tests with Parser
0.12.3 and Pascal-LanguageKit 0.10.7, no editable dependencies and unchanged
remaining pins. The kit also passes all 82 tests against published Parser.
ModEdit remains uncommitted and unpushed.
