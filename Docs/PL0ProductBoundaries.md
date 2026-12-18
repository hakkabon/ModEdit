# PL/0 editing and optional workbench services

ModEdit consumes `PL0Language` for editing, `PL0Execution` for compilation/Run
and `PL0Experiments` for all-engine comparisons. Its provider registry uses
`PL0ExecutableProvider`, so advertised compile/Run capabilities match the
products linked by this host. The editing-only provider and stdio server no
longer advertise those capabilities.

`PL0WorkbenchAdapter` retains the editing session and creates its comparison
session only on the first request. Comparisons reuse prepared lexical input and
retain native RNGLR state on subsequent requests. Compilation uses the same
session's cached analysis through the execution product's session extension.
No compiler or parser algorithm was moved into ModEdit.

The reference LL, generated SLR and Earley editing parsers remain available.
This step isolates runtime and comparison responsibilities; it does not rewrite
PL/0 semantics or bytecode lowering. The subsequent [semantic projection](PL0SyntaxSemantics.md) removes the semantic
token walker; [compilation](PL0SyntaxCompilation.md) now consumes those same syntax and semantic facts.

## Published integration

ModEdit requires published PL0-LanguageKit **0.17.0**, including its optional
execution and experiment products. The manifest, ecosystem snapshot and public
lockfiles record this release. The temporary PL/0 edit is removed; normal builds
do not require a local sibling checkout.

The sibling kit's `Docs/ProductBoundaries.md` documents product APIs and migration.
No commit, push or public tag is created by this integration.

Validation: all 419 editor tests and five focused workbench checks pass. The kit's
100 existing tests plus two new boundary checks pass. Its clean editing-server
build excludes execution and comparison-only modules. ModEdit, REPL and
Workbench experiment reports agree on all 30 observations; the two other
entry points were compiled unchanged in an isolated harness, not as full apps.

Published 0.17.0 integration: normal macOS packaging/resource verification,
the normal iPad simulator build and all five focused workbench checks pass
with no editable dependencies.
