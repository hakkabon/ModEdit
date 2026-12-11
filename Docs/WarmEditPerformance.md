# Warm-edit projection reuse

This campaign stays in ModEditCore. Baseline commit `acb5e93` uses the published
Lexer 0.12.4, Markdown-LanguageKit 0.2.2 and LaTeX-LanguageKit 0.4.6. No package
release, dependency override or public language-kit contract change is needed.

## Profile and changes

A separate four-second CPU sample of 501 alternating edits in a 256 KiB LaTeX
fixture found repeated rendered-run construction and substitution detection, as
well as shared parser/lexer array copying and document/map construction. The
[sample summary](Measurements/WarmProjectionProfileBefore.json) records inclusive
frame counts, which overlap between callers and callees and are not percentages
or elapsed times. Sampled workloads are excluded from the timing reports.

LaTeX projection now copies the parser's retained run prefix directly into its
reserved output buffer. A binary search identifies a contiguous run slice for
bulk copying. It reuses completed section titles, then projects only
the reparsed nodes. This relies on the production parser's existing checkpoint
contract: an empty construct stack and no unmatched brace opener. Recovered
zero-width closers do not need runs. An edit that changes earlier recovery rolls
back through the parser's restart boundary; projection does not guess a boundary
from the edit location.

Presentation now retains substitution/image metadata before the first affected
boundary. Markdown's reuse classification compares rendered runs and attributes,
so a reference-definition edit can invalidate earlier blocks. LaTeX uses the
parser's restart position. The boundary is also capped at the edit and backed up
to a complete unchanged line: image standalone status depends on that context.
Only later runs are inspected, using binary range searches. Their exact source
UTF-16 units are copied into a transient suffix buffer; a crossing run backs up
the comparison start. Full invalidations preserve the original UTF16View
bulk-copy path. Canonical-equivalence and control-character checks retain
their prior policy.

Retained metadata and newly computed metadata are assembled into one final flat
array with exact capacity. Entirely unchanged arrays can be shared. No extra
retained cache or index is added, and earlier value snapshots remain immutable.

## Measurement

The warm-only campaign uses the existing Unicode fixtures at approximately 64 and
256 KiB. Eleven alternating insert/delete edits occur at 90% of UTF-16 length;
the first observation is discarded. Each timed stage has its own autorelease
pool. Initial grammar compilation/construction and final correctness comparisons
are outside these intervals. The final harness additionally times full and
incremental metadata construction on the exact same prepared document. Their
order alternates each iteration, and both results must equal the active
presentation. This paired comparison separates the metadata improvement from
substantial run-to-run variation in the unchanged controls.

Run without competing builds or benchmarks:

```sh
MODEDIT_PROJECTION_BENCHMARK=1 \
MODEDIT_PROJECTION_WARM_ONLY=1 \
MODEDIT_PROJECTION_LABEL=local \
MODEDIT_PROJECTION_OUTPUT=/tmp/warm-projection.json \
swift test -c release --force-resolved-versions --filter ProjectionBenchmarkTests
```

For a diagnostic sample, optionally restrict `MODEDIT_PROJECTION_FORMAT` to
`latex` or `markdown`, set `MODEDIT_PROJECTION_SIZE` to `64` or `256`, and increase
`MODEDIT_PROJECTION_EDITS` (bounded to 3–501). `MODEDIT_PROJECTION_EDIT_PERCENT`
selects an edit position from 0 to 100 (default 90), recorded in the report.
The original campaign's cold stage
and defaults are preserved when warm-only mode is absent.

## Results

Optimized x86_64 builds on macOS 15.8.3. Times are medians in milliseconds.
Paired stages use the same prepared document and alternate execution order.

| Fixture | Full metadata | Prefix reuse | Full repeat | Reuse repeat |
| --- | ---: | ---: | ---: | ---: |
| Markdown 64 KiB | 1.922 | 0.223 | 1.842 | 0.224 |
| Markdown 256 KiB | 7.729 | 0.902 | 7.852 | 0.877 |
| Latex 64 KiB | 2.406 | 0.282 | 2.369 | 0.266 |
| Latex 256 KiB | 9.938 | 1.198 | 9.996 | 1.116 |

Metadata construction is about 8–9 times faster for these late edits.
This does not make the complete edit loop 8–9 times faster.

| Fixture | Presentation before | Final | Repeat |
| --- | ---: | ---: | ---: |
| Markdown 64 KiB | 7.015 | 6.262 | 6.328 |
| Markdown 256 KiB | 29.134 | 25.331 | 25.491 |
| Latex 64 KiB | 6.089 | 4.412 | 4.264 |
| Latex 256 KiB | 29.437 | 21.005 | 21.858 |

Whole-presentation medians improved in all four fixtures, but the paired
metadata comparison is the stronger evidence: independent-run parser, document
and native-style controls varied substantially. The final harness also adds the
paired stages, so before/after workload scheduling is not identical. Separate
projection/presentation medians must not be subtracted as an exact nested cost.

The early-edit check (10%, 256 KiB) deliberately retains much less source:

| Fixture | Full metadata | Prefix reuse |
| --- | ---: | ---: |
| Markdown | 7.698 | 8.266 |
| Latex | 10.519 | 10.340 |

Early rebuilding remains near full cost. Markdown incurs about 0.6 ms extra
metadata work in this run; LaTeX is similar to full rebuilding. This is a tradeoff
for avoiding most scanning and transient UTF-16 copying on late edits, not a
universal speedup. The early case reparses a much larger tail, and no early-edit
whole-presentation baseline was collected.

LaTeX run-prefix reuse has a smaller effect than metadata reuse; parser and full
map/display construction still dominate its large-document projection time. The
benchmark retains parser-only, document-only, range-query and native-style controls
to make those remaining costs visible. Fixtures contain formatted Unicode prose
and substitutions; image-loading or graphics performance is not measured.

Raw timing reports: [baseline](Measurements/WarmProjectionBefore.json),
[final](Measurements/WarmProjectionAfter.json),
[repeat](Measurements/WarmProjectionAfterRepeat.json),
[early edits](Measurements/WarmProjectionEarly.json). Source lengths, block counts
and run counts match between the late-edit reports; all timed metadata results
match the active presentation.

## Validation

All 424 editor tests pass with the final implementation and public dependencies.
The added differential cases compare every update with fresh construction,
including complete runs/maps, substitutions, images, styling and LaTeX sections.
They exercise retained snapshots, nested formatting, recovery changed by a later
closer, reference-definition edits, image-line context, Unicode and clearing the
document. Existing randomized localized-query tests also remain in the suite.

Core-boundary and ecosystem checks pass. The existing documentation-only
Incremental-Parsing 0.33.0/0.35.0 snapshot drift is unchanged. ModEdit's public pins
are unchanged; no editable dependency or package source changes are introduced.

## Remaining work

These are component measurements, not input-to-draw latency. Token, CST node,
rendered-run, block and source-map outputs remain flat. Copying retained values,
validating full document coverage, building the map/display text and relocating
a suffix still do linear work. Early edits and grammar changes may require much
more rebuilding than the measured late edits. The host's native-style control
covers one source line; it does not measure complete TextKit layout, preview or
all rendered-editor invalidation. Peak memory has not been measured.

The shared parser/lexer copies and map/display materialization remain candidates
for further profiles. This change does not introduce persistent arrays, weaken
coverage validation, increase editing limits or change parsing/recovery rules.
