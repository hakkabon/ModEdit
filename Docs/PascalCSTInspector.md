# Read-only Pascal CST inspector

Select **Pascal**, then open **Parser Inspector** in the toolbar. The inspector
shows native grammar rules and terminal tokens, with expandable branches and
clickable line/column locations. Clicking selects the corresponding original
source range; it does not edit source or apply a repair. The list stays aligned
top-left and scrolls horizontally for long labels.

## What the tree means

The display is a bounded CST/parse-forest outline, not a separately parsed tree
or a guessed reconstruction from tokens. Earley's existing forest is the source
of the grammar structure. Comments and whitespace are not extra tree nodes:
the native parser consumes significant tokens. Grammar-owned generated-rule
metadata hides EBNF lowering helpers without guessing from label prefixes.
Authored empty productions remain visible. Terminal spellings come from the
existing lexer through the parser-owned original-token mapping.

- **Accepted:** grammar structure for an accepted source. Ambiguous productions
  retain separate alternatives; the inspector does not arbitrarily choose one.
- **Recovered:** the corrected parse is displayed in original source coordinates.
  Missing terminals have a `[missing]` marker and a zero-width source anchor.
  Source removed by recovery has separate location links, rather than appearing
  as a token the parser consumed. Rule ranges may enclose removed source.
- **Partial:** only completed native grammar fragments are available. This is
  explicitly labeled and does not claim a complete accepted CST.
- **No snapshot:** there may be no trustworthy native structure yet. Use Problems
  for diagnostics; the inspector does not invent a token-scanning fallback.

Empty productions are marked `[empty]`, distinct from missing terminals. Cycles
are shown as references rather than expanded forever. The default projection
limits are 5,000 visible rows and 128 visible levels, with a separate graph-visit
budget; omitted branches are marked. These are display limits, not parser limits.

The inspector has no formatter, Run button, parser-engine selector or recovery
buttons. Repairs remain in Problems. This increment does not add Pascal folding,
selection expansion or a second Token Stream display.

## Ownership and reuse

| Component | Responsibility |
| --- | --- |
| Parser `ParseSyntaxInspection` | Generic bounded native-forest projection; uses `ParseRecoverySourceMap` for all UTF-16 ranges and original token indices |
| Parser `ParseSyntaxInspectionSession` | Optional query on an already-analyzed session; has no dependency on a language kit or ModEdit |
| Pascal `inspectSyntax()` | Exposes the existing accepted/recovered/fragment forest, lazily caches its projection per revision, and forwards real token spellings |
| ModEdit `EditorSessionProvider` | Binds the document lifecycle and optional inspection query to exactly the same session |
| ModEdit `ParserSyntaxInspector` | Disclosure controls, read-only labels and source navigation; contains no Pascal recognition or source-map reconstruction |

Opening the inspector does not run another parser. While hidden, inspection is
not requested. The outline is rebuilt lazily after a revision change; it does
not claim incremental projection reuse. Source edits and format changes clear
the old snapshot. A late reply or source-link action is rejected unless it
belongs to the current document analysis/revision. Other providers can adopt the
same optional Parser query and native adapter flag.

The generic projection is 114 Swift lines including its protocol and value
contract. Pascal adds 26 runtime lines including comments, taking its runtime
from 1,579 to 1,605 lines, with no new Pascal runtime files. Language-Tooling and
the parser engines require no new parsing or transport implementation.

## Validation and public adoption

All 46 Parser tests pass in an isolated copy using public dependencies, preserving
pre-existing development overrides in its normal checkout. All 82 Pascal tests
pass, including accepted/recovered/partial snapshots, cache invalidation and
fresh/incremental range agreement. All 449 permanent editor tests pass, and an
additional temporary native visual-capture test passes. Coverage includes source
selection, missing/deleted ranges, hidden-inspector behavior, shared-session use
and rejection of late replies after a language change. The temporary test was
removed after visual inspection; all 15 focused inspector/capability/service
tests also pass after the final view-state cleanup.

The APIs are published in **Parser 0.12.3** at
`817a198712cf3fadd2221d87b8e7abb4b84eccd2` and **Pascal-LanguageKit 0.10.7** at
`ba0be8bd8316f8461c40e4f8ac7dcb6c67ca7777`. ModEdit uses these normal public
dependencies. The temporary Parser/Pascal overrides have been removed; other
dependency pins stay unchanged. ModEdit remains uncommitted and unpushed.


Public-release verification: all 82 Pascal tests pass against published Parser
0.12.3, and all 449 ModEdit tests pass against both published releases. ModEdit
and Pascal have no editable dependency overrides; every other ModEdit pin is
unchanged. Parser's pre-existing local Grammar development override is preserved
and was not used for the clean package validation.
