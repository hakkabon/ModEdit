# Parser and source-map materialization

This implementation and its release/adoption complete the current bounded
optimization series. Return to editor and language-authoring work. Further storage redesign should start from a practical
responsiveness or memory problem in a real project.

Baseline: ModEdit `57aa835`, Lexer 0.12.4, Markdown-LanguageKit 0.2.2 and
LaTeX-LanguageKit 0.4.6. The measured candidates are now published:

| Package | Tag | Commit |
| --- | --- | --- |
| Markdown-LanguageKit | 0.2.3 | `a3a0a4d2f55de2f7531045c40f6ab367a1836768` |
| LaTeX-LanguageKit | 0.4.7 | `47eb525503bb2791ccc24555dbfc7b9401a7061f` |

## Changes in the owning packages

RenderedTextCore previously traversed every run separately for coverage
validation, source/display entries and display-text assembly. An internal
SourceDisplayMap builder now constructs entries during the existing validation
loop; display text is appended there too. The order and content of the validation
checks are unchanged. If a later run fails, temporary construction state is
released and no partial document escapes. The frozen entry array, eager display
string, hashing and source/display mapping policies retain their contracts.

Display text grows with actual visible text, rather than reserving the entire
source: a document can consist entirely of hidden syntax. Entry capacity is
reserved using the known run count. The document's UTF-16 source length is read
from the validated frozen map instead of recounting an immutable String.

LaTeXParser's brace-pairing scratch array is now indexed relative to its restart.
It contains only the reparsed token suffix; the retained prefix no longer needs
allocation/zeroing in that array. Pairing, checkpoint selection, recovery, returned
nodes and token positions are unchanged. This is allocation cleanup, not another
parser engine or an expansion of state reuse.

## Evidence and reproduction

The preceding [warm-edit profile](Measurements/WarmProjectionProfileBefore.json)
identified document/map construction and parser/lexer array copying among the
remaining costs. This campaign measures prepared-run document construction and
parser-only edits separately from full projection/presentation updates.

```sh
MODEDIT_PROJECTION_BENCHMARK=1 \
MODEDIT_PROJECTION_WARM_ONLY=1 \
MODEDIT_PROJECTION_LABEL=local \
MODEDIT_PROJECTION_OUTPUT=/tmp/parser-map.json \
swift test -c release --filter ProjectionBenchmarkTests
```

Fixtures, checks and paired metadata stages match the
[warm-edit campaign](WarmEditPerformance.md): approximately 64/256 KiB of formatted
Unicode prose, eleven alternating single-unit edits, first sample discarded,
per-operation autorelease pools, fresh-result comparisons outside timing. Default
position is 90%; the early control sets `MODEDIT_PROJECTION_SIZE=256` and
`MODEDIT_PROJECTION_EDIT_PERCENT=10`. No competing builds ran during measurements.
Temporary editable dependencies are used only for candidate validation.

## Results

Optimized x86_64 macOS 15.8.3 builds; medians in milliseconds. The document-only
stage reuses prepared runs and includes validation, mapping and display text.

| Fixture | Document before | Candidate | Repeat |
| --- | ---: | ---: | ---: |
| Markdown 64 KiB | 1.597 | 1.205 | 1.286 |
| Markdown 256 KiB | 7.702 | 6.217 | 5.508 |
| Latex 64 KiB | 1.255 | 1.003 | 0.905 |
| Latex 256 KiB | 5.680 | 4.176 | 4.198 |

Late-edit document materialization improves about 19–29% across the two
candidate runs. The parser stage does not establish a reliable speedup:

| LaTeX fixture | Parser before | Candidate | Repeat |
| --- | ---: | ---: | ---: |
| 64 KiB | 2.620 | 2.473 | 2.424 |
| 256 KiB | 11.558 | 11.709 | 13.638 |

The parser change is retained for its directly bounded temporary allocation,
not a claimed CPU gain. Its unchanged parser/lexer work still dominates many edits.

The early-edit control (10%, 256 KiB) preserves the materialization benefit:

| Fixture | Document before | Candidate | Presentation before | Candidate |
| --- | ---: | ---: | ---: | ---: |
| Markdown | 7.888 | 6.671 | 43.450 | 43.218 |
| Latex | 5.770 | 4.085 | 47.219 | 46.151 |

Whole-update timings are less consistent than the isolated materialization stage.
The early control particularly shows that reducing document construction does not
remove the much larger parsing/projection cost. These are component measurements,
not input-to-draw latencies; independent medians are not exact nested-stage sums.

Raw reports: [baseline](Measurements/ParserMapBefore.json),
[candidate](Measurements/ParserMapAfter.json),
[repeat](Measurements/ParserMapAfterRepeat.json),
[early baseline](Measurements/ParserMapBeforeEarly.json),
[early candidate](Measurements/ParserMapAfterEarly.json). Source lengths, block
counts, run counts and edit positions match in each comparison.

## Validation

107 Markdown tests, 72 LaTeX tests and 424 editor tests pass. The suites cover
Unicode spelling, graphemes assembled across runs, hidden/expanding projections,
boundary affinities, invalid coverage, late errors and their precedence,
checkpoint reuse, recovery, random edits versus fresh parses, EOF-only tails,
retained snapshots and clearing documents. Both package lockfiles are preserved,
including the pre-existing local LaTeX lockfile refresh.

## Deliberate stopping point

Source-map entries, tokens, CST nodes and rendered runs remain flat immutable
arrays. Retaining a prefix or relocating a suffix still copies values, and eager
display text still materializes the complete output. The parser scratch change
reduces temporary space; it does not remove those output costs. Peak memory has
not been measured, so no overall memory-footprint claim is made.

This pass does not justify replacing those contracts with persistent collections
or introducing parser slices solely to remove the last linear operation. Treat
the published release/adoption as the consolidation step completing this series;
resume profiling for a demonstrated user-visible bottleneck.

## Public adoption

ModEdit now requires Markdown-LanguageKit 0.2.3 and LaTeX-LanguageKit 0.4.7 in
its manifest, lockfile and ecosystem snapshot. All 424 editor tests also pass
with `swift test --force-resolved-versions` against those public releases.
Only these two resolved package versions changed. Editable overrides were removed,
the original empty package-directory structure was restored, and both local
package lockfiles were preserved. Core-boundary and ecosystem checks pass with
the existing Incremental-Parsing documentation-only snapshot drift unchanged.

The package source/tests are committed and published. ModEdit's adoption changes,
measurements and this report remain uncommitted and unpushed.
