# Pascal architectural trial: current state

The compact-profile architectural gates pass with explicit correctness and
responsiveness limits. The [verdict and maintenance assessment](../../Pascal-LanguageKit/Docs/ArchitectureVerdict.md)
is the current decision record. The [author guide](../../Pascal-LanguageKit/Docs/Authoring.md)
explains file ownership and extension instructions. Earlier measurements remain
in [the historical trial notes](PascalArchitectureTrialHistory.md).

## What ModEdit consumes

The published Pascal 0.10.14 / Earley 0.10.9 releases supply grammar-driven
analysis, native incremental parsing, bounded recovery, mapped syntax inspection,
scopes, fixed-record navigation and receiver-aware completion. The kit owns
Pascal's policy; ModEdit owns document lifetime, presentation and source edits.
There is no Pascal scanner, semantic resolver or recovery algorithm in the UI.

Automatic analysis runs when a Pascal file opens or source is pasted. Problems
shows original-source ranges and excerpts. Complete and Go to Definition use
the existing session. Repairs carry concrete text, a diagnostic link and a
revision; undo and stale-action rejection use the normal editor path.

Complete misplaced declaration sections retain useful tooling while remaining
invalid. A missing colon can have a separate proven insertion, leaving its order
error visible. Applying it triggers normal reanalysis before the declaration is
used for continuation. No source relocation is invented.

Manual examples are [collected here](../Examples/PascalTrial/README.md), including
`DeclarationOrder.pas` and `MissingColon.pas`.

## Closing correctness campaign

Pascal's bounded campaign uses the reported datatype, fixed-array, corrected
subroutine and control-flow programs. Eight deterministic errors are followed
by restoration and fresh-analysis comparisons. Provider checks compare actual
completion and definition results across a broken and restored record section.
The [measurement record](../../Pascal-LanguageKit/Docs/Measurements/PascalCorrectnessCampaign.md)
keeps timing observations separate from correctness evidence.

The campaign exposed a missing `of` insertion preference for case statements.
Pascal 0.10.14 includes the authored keyword in the existing policy; it adds no
runtime file or shared parser API. ModEdit adopts that public release. The
current local override is only Earley 0.10.10, whose internal production-hash
reuse and original-chart probe improve recovery responsiveness. The
[follow-up measurements](../../Pascal-LanguageKit/Docs/Measurements/RecoveryResponsiveness.md)
record a 0.44-second edited-analysis median against a 0.58-second baseline,
with unchanged repair selection and 1,939-state work.

## What remains a separate decision

The 731-byte datatype example can spend seconds in debug repair analysis. Candidate
count is not a wall-clock responsiveness guarantee. Completion/continuation
rebuild prefix recognition; semantic identity stability does not establish
avoided semantic computation. These limits constrain product-readiness claims.

General type checking, variants/with, a formatter/compiler, Pascal stdio LSP
transport and Pascal iPad adoption are follow-on projects. The small grammar
extension demonstrates locality, but its completion was collaborative; an
independent human assessment of authoring effort remains meaningful.

Before expanding the language, use the current profile and judge whether the
source/guide are manageable. The next measured engineering task is the large
missing-final-`end` recovery case, with an explicit document-size and response
budget. The architectural trial need not keep growing to cover all Pascal.
