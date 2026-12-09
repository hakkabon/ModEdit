# Org authoring profile

Org-LanguageKit provides `.org` source editing, kit-owned syntax highlighting, rendered preview/export and linked recovery fixes. The initial presentation is source plus preview; hybrid rendered editing is deferred.

The kit owns executable block and inline grammars. Grammar reads their BNF/lexical definitions; Lexer performs restart/convergence; LL-Parsing owns native trees, accepted-rule reuse and delimiter recovery. ModEdit contains only the provider, file-type, preview and recovery-UI adapters.

The first profile supports headings, TODO/DONE states, flat lists/checkboxes, properties drawers, title/author/date/language metadata, basic emphasis/monospace, HTTP(S) bracket links and source/example blocks. Drawers and metadata stay editable but are omitted from preview. Matched source blocks keep all contents literal. Unclosed blocks/drawers can recover before a following heading so later prose remains visible.

Includes, Babel execution and raw HTML are inactive. Tables, nested lists, scheduling/agenda features, custom TODO states, footnotes, citations and internal/file link resolution remain outside this profile. Recognized unsupported constructs receive information notices and remain literal.

Closing fixes use actual document line endings. A validated multiline repair such as `#+end_src` displays a return symbol (`↵`) in its inline ghost; the underlying edit inserts real line endings. Arbitrary parser category names remain excluded from ghost hints.

Org-LanguageKit 0.1.1 is published at `d2c33656e6b0c5c8125eaa81bce2549211e58709`. ModEdit uses its public GitHub dependency without a local override.

## Validation

The initial candidate passed all nine kit tests, including the seeded 100-edit incremental/fresh analysis-and-preview campaign, and the full 393-test ModEdit suite. Real-window cases cover inline closers, `#+end_src` and `:END:`, including Problems actions, ghost hints, stale-fix rejection and undo. The public dependency handoff is complete; current release checks are documented in [Release consolidation](ReleaseConsolidation.md).
