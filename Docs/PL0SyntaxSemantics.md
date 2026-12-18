# Parser-owned PL/0 semantics

The kit now derives declaration, scope and reference roles from its normalized
parser-owned CST. ModEdit needs no language-specific implementation changes.
The CST inspector can display the additional DeclarationName, ConstDefinition,
AssignmentTarget and ProcedureReference nodes. Missing/skipped terminals do not
introduce semantic bindings; recovered statements remain available for navigation.

Existing PL/0 binding rules, stable token IDs and dependency-cache checks remain
in the kit. Output scopes are rebuilt while walking syntax; this does not claim
native semantic subtree reuse. The compiler's token-directed lowerer is unchanged.
See the sibling kit's Docs/SyntaxSemantics.md for ownership and contract details.

Validation: 107 kit tests and the full 419-test editor suite pass. After the final
trivia-aware scope adjustment, all 30 PL/0-focused editor tests pass again.
This is automated evidence, not manual UI testing.

Published integration: ModEdit requires PL0-LanguageKit 0.17.1, recorded in the
manifest, ecosystem snapshot and public lockfiles. The temporary PL/0 edit is
removed; no local sibling checkout is needed for normal builds.
ModEdit remains uncommitted and unpushed.

Published-release verification: normal macOS packaging/resource checks, the
normal iPad simulator build and all 30 PL/0-focused editor tests pass with
0.17.1 and no editable dependencies.

The subsequent [syntax-directed compiler](PL0SyntaxCompilation.md) consumes
these semantic facts without a parallel compiler token parser.
