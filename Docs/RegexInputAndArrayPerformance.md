# Regex input and diagnostic assembly

Measured on 2026-12-11 with optimized builds. Baseline: public Lexer 0.12.3,
Markdown-LanguageKit 0.2.2 and LaTeX-LanguageKit 0.4.6. The candidate changes only
Lexer; ModEdit adds a cold-construction stage to the existing projection campaign.

## Changes

Prepare immutable Foundation regex input for scans beginning at offset zero.
Restarted scans retain the direct bridge to avoid preparing the full input for a
short scan. Neither path changes whole-source anchors,
lookaround, UTF-16 offsets or matching options. Assemble source-ordered diagnostics
into one reserved buffer using binary prefix/suffix boundaries. This ordering is
an internal guarantee of GrammarDrivenLexer; external scanners keep the original
conservative fallback and require no new public conformance.

An element-array rewrite was measured and removed: it did not establish a
consumer benefit. Token and element arrays remain flat, suffix relocation remains
linear, and prior snapshots remain immutable. Native regex preparation can consume
additional transient memory; peak memory was not measured.

## Component results

Median milliseconds; approximately 256 KiB. Before/candidate/repeat are independent
runs, with the first sample discarded. These stages are not keystroke latency.

| Case | Before | Candidate | Repeat |
| --- | ---: | ---: | ---: |
| Full native Unicode regex scan | 145.863 | 116.561 | 115.764 |
| Full Cocoa Unicode regex scan | 118.581 | 113.255 | 112.267 |
| Diagnostic-rich edit at 10% | 45.618 | 21.727 | 21.369 |
| Diagnostic-rich edit at 90% | 35.556 | 13.018 | 13.431 |
| Trivia-rich edit at 10% | 11.799 | 10.781 | 11.156 |
| Trivia-rich edit at 90% | 6.195 | 5.544 | 5.267 |

The diagnostic improvement is repeatable. Small differences in ordinary trivia
assembly are insufficient evidence for a general typing-speed claim.

Raw data: [before](Measurements/RegexArraysBefore.json),
[candidate](Measurements/RegexArraysAfter.json),
[repeat](Measurements/RegexArraysAfterRepeat.json). Counts and scanned UTF-16
lengths match across all three reports, including 64 KiB fixtures.

## Consumer measurements

The projection campaign separately measures initial construction, parser edits,
document materialization, projection, presentation, span lookup and native styling.
Cold construction uses warmed shared grammar rules but a new projection instance.
Three cold samples and ten update samples remain after warmup removal. Fixtures
contain emoji, accented text and formatting; updates alternate insertion/deletion
near 90% of the source. Correctness checks run outside timing intervals.

Every timed stage now drains its own autorelease pool. Without that scope,
Foundation temporaries from cold scans could accumulate into later measurements.
Baseline and candidate use the identical harness. The original unscoped timings
are superseded by these reports.

Median milliseconds at approximately 256 KiB:

| Stage | Baseline | Baseline repeat | Candidate | Candidate repeat |
| --- | ---: | ---: | ---: | ---: |
| LaTeX cold projection | 773.818 | 738.988 | 335.618 | 340.237 |
| LaTeX parser edit | 10.077 | 10.865 | 8.737 | 10.237 |
| LaTeX projection edit | 18.926 | 20.208 | 16.216 | 18.823 |
| LaTeX presentation edit | 28.900 | 30.010 | 25.464 | 26.478 |
| Markdown cold projection (control) | 2446.971 | 2406.312 | 1950.308 | 1962.931 |
| Markdown projection edit (control) | 26.750 | 28.615 | 21.192 | 21.328 |

Cold LaTeX construction improves consistently. Warm-update results and the
unaffected Markdown control vary across runs; this does not establish a general
warm-update improvement. These measurements do not justify removing further
flat-array copies or claiming whole-editor latency gains. Peak memory remains
unmeasured.

Raw reports: [baseline](Measurements/RegexProjectionBefore.json),
[baseline repeat](Measurements/RegexProjectionBeforeRepeat.json),
[candidate](Measurements/RegexProjectionAfter.json),
[candidate repeat](Measurements/RegexProjectionAfterRepeat.json). Source lengths,
block counts and run counts match across all reports.

## Correctness

All 47 Lexer tests pass, and all 420 editor tests pass with the published
Lexer 0.12.4 resolved from GitHub.
The Lexer suite covers Unicode, combining marks, emoji, CRLF, absolute anchors,
lookaround, nonzero restart positions, lossless text, diagnostics, source positions,
retained snapshots, external scanners and scanners declining convergence. Fresh
and incremental results agree. The editor suite validates the shared consumer.
Core-boundary and ecosystem checks also pass, with the existing documentation-only
Incremental-Parsing version drift unchanged.

## Reproduction

Run the opt-in Lexer benchmark described in
[Lexer documentation](../../Lexer/Docs/RegexInputAndAssembly.md). For the editor:

```sh
MODEDIT_PROJECTION_BENCHMARK=1 \
MODEDIT_PROJECTION_LABEL=local \
MODEDIT_PROJECTION_OUTPUT=/tmp/projection.json \
swift test -c release --filter ProjectionBenchmarkTests
```

Candidate editor measurements use a temporary SwiftPM editable Lexer dependency.
The temporary override was removed after validation. Lexer 0.12.4 was published
at commit `82e27280f7e3f0529fc3916dbf0d175f0f6d1145`; ModEdit now pins that public
release in its lockfile and ecosystem snapshot. The baseline reports remain
Lexer 0.12.3. No timing thresholds run in ordinary tests.
