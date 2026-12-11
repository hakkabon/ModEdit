# Pascal: architectural and maintenance trial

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

`PascalAuthoringTrialTests.emptyArgumentListDialectNeedsGrammarEditsOnly` compiles
an isolated variant allowing empty actual parameter lists. Two EBNF fragments
change; no runtime Swift implementation changes. It tests recognition and symbol
navigation through the same provider API. Other tests rename a terminal, alter a
keyword's authored spelling, and replay literal repairs without token-name
knowledge. This exercises Grammar's real combined grammar reader, Lexer's real
scanner and the shared Earley engine; it does not install a second pipeline.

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
DOTPreviewLayout (106 lines), DOTSVG (143) and DOTPDF (259); Swift-Layout already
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
