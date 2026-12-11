# Measured projection work

This increment targets ModEditCore's rendered-editor presentation, shared by the
macOS and iPad hosts. It changes substitution detection and localized span
queries. Parser packages, document storage, source/display maps and language-kit
interfaces retain their existing contracts.

## Why this path

The optimized LaTeX stage campaign at ModEdit `ffdfc2aeb448a4b0619e877cb6618d7cef9377ef`
measured the following component medians at approximately 256 KiB:

| Edit position | Model edit | Cold snapshot | Parser | Bindings/diagnostics | TextKit edit/layout |
|---|---:|---:|---:|---:|---:|
| 10% | 0.021 ms | 0.257 ms | 42.919 ms | 17.309 ms | 2.083 ms |
| 90% | 0.020 ms | 0.308 ms | 15.722 ms | 7.422 ms | 0.336 ms |

These measurements do not justify a parser-slice interface or an NSTextStorage
replacement as the next intervention. Parsing and projection deserve closer
attention first. [Recorded stage medians](Measurements/EditingStagesBaseline.json).

A separate Markdown/LaTeX campaign measures `EditorProjection.apply` and
`RenderedEditorPresentation.apply`, which includes that projection plus editor
substitution/image metadata. At 256 KiB, the baseline presentation medians were
62.8 and 78.6 ms, versus 39.8 and 53.6 ms for the underlying projection alone.
Separate medians cannot be subtracted to establish an exact nested-stage time,
but they identify a substantial wrapper cost worth sampling.

A separate three-second CPU sample of the optimized baseline test process found
Unicode canonical-normalization comparisons, scalar general-category lookups,
and source-substring creation under `makeSubstitutions`. The sample is diagnostic;
it is not used for the timing results below.

## Changes

- Ordinary prose now takes an exact UTF-16 spelling comparison before allocating
  a source substring, checking scalar categories, or performing canonical Unicode
  comparison. Nonidentical spellings retain the prior checks, including canonical
  equivalence and repaired surrogate behavior. Substitutions such as entities and
  `\alpha` retain their previous display policy.
- Range queries binary-search the existing ordered block and run arrays, then
  visit intersecting runs. The RenderedDocument coverage validation supplies the
  ordering guarantee. This is particularly useful for LaTeX's single large block.
  Queries still return complete intersecting runs, preserving raw caret-line and
  glyph-substitution behavior.
- Fully out-of-document query ranges return an empty result before constructing
  the clipped range, including negative ranges.

The spelling check uses one transient UTF-16 array per metadata rebuild, roughly
two bytes per source UTF-16 unit plus array overhead. It adds no retained index or
per-block cache. This is a CPU/memory tradeoff; large-file peak memory has not been
measured here. Whole-document projection, source-map construction and metadata
traversal still perform linear work.

## Reproduction

Run without a competing build or benchmark:

```sh
MODEDIT_PROJECTION_BENCHMARK=1 \
MODEDIT_PROJECTION_LABEL=local \
MODEDIT_PROJECTION_OUTPUT=/tmp/projection.json \
swift test -c release --filter ProjectionBenchmarkTests
```

Or use `scripts/benchmark-large-files.sh projection`. The output environment
variables are optional. The benchmark is disabled during normal tests.

The fixtures repeat Unicode prose (accented text and an emoji ZWJ
sequence), formatting and substitutions to approximately 64 or 256 KiB of UTF-8.
Each document is edited at 90% of its UTF-16 length: eleven alternating single-unit
insert/delete edits, with the first observation discarded. Projection-only and
presentation updates run independently against the same edit sequence.

Localized queries cover 60 UTF-16 units near that position. Each observation
averages 100 varying queries; fifteen batches remain after one warmup. Native
styling measures attributes on one line in NSTextStorage, with precomputed spans;
it excludes text insertion, layout, drawing and preview. The benchmark checks
source equality and compares the final presentation to a fresh build outside the
timed intervals.

## Results

Local release runs on x86_64 macOS 15.8.3, Swift 6.1.2. All figures are component
medians, not end-to-end keystroke latencies or portable performance guarantees.
The first optimized run also ran the focused correctness suites. The repeat
runs only the benchmark; its projection-only timings varied too. Both runs show
lower presentation-update medians across all four fixtures.

| Fixture | Presentation before | First optimized run | Benchmark-only repeat |
|---|---:|---:|---:|
| Markdown 64 KiB | 15.843 ms | 12.081 ms | 11.088 ms |
| Markdown 256 KiB | 62.839 ms | 52.512 ms | 47.606 ms |
| LaTeX 64 KiB | 17.196 ms | 14.235 ms | 13.107 ms |
| LaTeX 256 KiB | 78.605 ms | 68.270 ms | 56.572 ms |

| Fixture | Span query before | First optimized run | Benchmark-only repeat |
|---|---:|---:|---:|
| Markdown 64 KiB | 3.315 µs | 2.004 µs | 1.985 µs |
| Markdown 256 KiB | 7.981 µs | 1.960 µs | 1.986 µs |
| LaTeX 64 KiB | 38.299 µs | 2.201 µs | 2.112 µs |
| LaTeX 256 KiB | 187.862 µs | 2.255 µs | 2.109 µs |

The LaTeX fixtures contain one block with 10,161 and 40,671 runs. The Markdown
fixtures contain 1,658 and 6,636 blocks. The raw artifacts include source UTF-16
lengths, all retained samples, projection-only controls and native-style results:

- [Baseline](Measurements/ProjectionBefore.json)
- [First optimized run](Measurements/ProjectionAfter.json)
- [Benchmark-only repeat](Measurements/ProjectionAfterRepeat.json)

## Correctness and remaining decisions

`ProjectionRangeQueryTests` applies deterministic Unicode edits to Markdown and
LaTeX, comparing localized queries with fresh full-projection filtering after
every edit. It covers raw caret lines, partial runs, surrogate interiors, empty
queries and out-of-document ranges. Existing presentation and window tests cover
substitutions, images, hidden syntax, caret movement and native rendering.
The focused release run passed 19 tests; the complete normal editor suite passed
420 tests. Core-boundary, capability-documentation and whitespace checks passed.

The remaining larger costs are in parser/projection materialization and semantic
analysis. A later campaign should isolate those components before changing their
shared APIs. TextKit storage and parser slices remain candidates when native
insertion/layout, snapshot cost or memory profiles demonstrate a larger benefit.
This campaign does not change rendered-editing/preview caps or establish a
whole-window typing speedup.

## Follow-up: parser and document construction

The [materialization campaign](MaterializationPerformance.md) separately profiles
parsing and rendered-document construction, then moves reusable text capture into
Lexer and RenderedTextCore and reduces output-buffer growth.

The [warm-edit campaign](WarmEditPerformance.md) now reuses validated prefixes
and measures full versus incremental metadata construction within the same run.
