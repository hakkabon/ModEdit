# Parser and projection materialization

The follow-up to [projection profiling](ProjectionPerformance.md) targets shared
text ownership and flat output construction. No parsing/recovery rules, source
coordinates or rendered-editing limits change.

## Ownership and implementation

- **Lexer:** `GrammarDrivenLexer` captures a native UTF-8 String once for a token
  and its lossless element. Restart/convergence retains that representation, so
  parsers and projections reuse it instead of repeatedly decoding a Cocoa
  substring. Trivia and invalid input retain exact logical spelling and UTF-16
  coordinates. This is shared scanner policy, rather than another language-kit
  cache.
- **Markdown-LanguageKit / RenderedTextCore:** `RenderedRun` likewise owns native
  display text at construction, covering renderers outside the Grammar lexer.
  Document display text is assembled directly from runs, without temporary
  per-block strings or arrays of run strings. Source/display map entries reserve
  their known run count. The complete cached display string and validated map
  remain eager, immutable values.
- **LaTeX-LanguageKit:** the parser reserves its output slab before copying the
  checkpoint prefix and appending the reparsed suffix. The estimate uses the
  current suffix, with small-edit headroom; clearing a large document does not
  reserve the old tree's size. The prefix still copies into a flat array; this
  does not introduce persistent tree storage or additional parser-state reuse.
- **ModEditCore:** the projection reserves its run array using the CST node
  count, a safe upper bound because zero-width recovery nodes are omitted.

The two text-ownership boundaries use the same Swift standard-library operation.
Already-native strings need no further decoding. Neither boundary normalizes
Unicode spelling or adds a retained cache/index. Raw source strings are unchanged.

## Evidence and reproducibility

The baseline is ModEdit `4b8e8a2` with the expanded benchmark only, using Lexer
0.12.2, Markdown-LanguageKit 0.2.1 and LaTeX-LanguageKit 0.4.5. The measured changes are published as Lexer 0.12.3,
Markdown-LanguageKit 0.2.2 and LaTeX-LanguageKit 0.4.6.

The earlier CPU sample found foreign-string decoding/append work under
RenderedDocument construction. A follow-up sample after the first rendering
change found that decoding had moved to run creation. Capturing text in Lexer
allows unchanged token values, and hence LaTeX's retained CST prefix, to reuse
that work across edits. Sampled runs are excluded from the timing tables.

```sh
MODEDIT_PROJECTION_BENCHMARK=1 \
MODEDIT_PROJECTION_LABEL=local \
MODEDIT_PROJECTION_OUTPUT=/tmp/materialization.json \
swift test -c release --filter ProjectionBenchmarkTests
```

The fixtures and warmup/sample rules are the same as the previous campaign:
approximately 64/256 KiB of Unicode prose, eleven alternating edits at 90% of
UTF-16 length, with the first observation discarded. The benchmark now separately
times LaTeX parsing and rebuilding a RenderedDocument from the current source and
runs. A rebuilt document's map and exact UTF-8 display are checked outside timing.
It also retains complete projection/presentation timings, localized query and
native-style controls, and final incremental-versus-fresh checks.

The document-only stage reuses prepared runs. Text preparation moves between
stages, so its speedup is not the whole pipeline's speedup; the complete update
columns show the consumer-visible component costs. Separate medians are not sums.
All runs used x86_64 macOS 15.8.3 and Swift 6.1.2. The first final run also ran the
sequential LaTeX component benchmark; the repeat ran only this benchmark. Neither
run had a competing build. These are local component measurements, not keystroke
latencies or portable performance guarantees.

## Results

Milliseconds, medians. Both final runs use the three candidates subsequently
published under the release tags listed below.

| Fixture | Stage | Before | Final | Repeat |
|---|---|---:|---:|---:|
| Markdown 64 KiB | document-materialization | 4.754 | 1.538 | 1.479 |
| Markdown 64 KiB | projection-edit | 9.344 | 5.738 | 5.723 |
| Markdown 64 KiB | presentation-edit | 12.669 | 7.313 | 7.420 |
| Markdown 256 KiB | document-materialization | 21.391 | 7.169 | 6.989 |
| Markdown 256 KiB | projection-edit | 39.812 | 22.524 | 23.820 |
| Markdown 256 KiB | presentation-edit | 50.674 | 34.153 | 34.382 |
| Latex 64 KiB | parser-edit | 4.359 | 1.911 | 1.999 |
| Latex 64 KiB | document-materialization | 6.575 | 1.056 | 1.042 |
| Latex 64 KiB | projection-edit | 11.379 | 3.634 | 4.129 |
| Latex 64 KiB | presentation-edit | 15.211 | 5.864 | 6.610 |
| Latex 256 KiB | parser-edit | 19.536 | 8.431 | 9.573 |
| Latex 256 KiB | document-materialization | 27.978 | 5.012 | 5.034 |
| Latex 256 KiB | projection-edit | 55.779 | 18.881 | 21.488 |
| Latex 256 KiB | presentation-edit | 66.860 | 28.618 | 26.971 |

[Baseline samples](Measurements/MaterializationBefore.json) ·
[Final samples](Measurements/MaterializationAfter.json) ·
[Repeat samples](Measurements/MaterializationAfterRepeat.json).

An additional LaTeX stage run exercised edits at 10% and 90%. Its current parser
medians were 13.464/8.409 ms at 256 KiB, versus 42.919/15.722 ms in the earlier
[stage baseline](Measurements/EditingStagesBaseline.json). This older baseline
used the same parser/lexer releases as this campaign's baseline but was collected
separately; treat it as supporting context rather than a controlled paired result.

## Validation and tradeoffs

The package suites cover lexical fidelity/identity across relocation, exact
Unicode spelling, repaired Cocoa input, canonical equality/hashing, hidden and
expanding runs, source/display offsets, recovery and random edits against fresh
parses. The editor suite exercises the integrated providers, all parser comparison
paths, navigation, rendered editing, repairs and previews. Optimized stdio smoke
workflows validate Markdown and LaTeX independently of the editor. The final
candidate passed 420 editor, 44 Lexer, 105 Markdown and 71 LaTeX tests, both
optimized stdio workflows, core-boundary/capability checks and whitespace checks.

Native strings are prepared earlier and retained with reusable values. That may
change allocation sizes and lifetimes; peak memory has not been measured. Capacity
reservations reduce output-buffer growth, but token/node/run arrays, source maps
and display text still perform linear materialization. Neither this campaign nor
the earlier rope work makes the full editing loop logarithmic. Regex input bridging
and the remaining flat-array copies are candidates for later profiles.

## Published release adoption

The user published the tested packages. Their annotated tags resolve to:

| Package | Tag | Commit |
|---|---|---|
| Lexer | 0.12.3 | `ce52b3d7bccde35ec63d4cd2db040e406d997bcb` |
| Markdown-LanguageKit | 0.2.2 | `56417e095f04e53bccc43f285855cdf917f46840` |
| LaTeX-LanguageKit | 0.4.6 | `5992d50c25718b28367ea8ae1e6529f0495a461c` |

ModEdit's manifest now requires the new kit versions. Its Package.resolved and
ecosystem snapshot record these exact public releases, including Lexer 0.12.3.
The remaining LaTeX checkout override has been removed; both the editor and the
kit use normal public dependencies. The kit's local lockfile gained its public
Lexer pin during that cleanup.

The normal public graph passed `swift test --force-resolved-versions`: all 420
editor tests and all 71 standalone LaTeX tests. Exact tag commits, absence of
editable dependencies, ecosystem pins, core boundaries and capability documents
were checked. The existing Incremental-Parsing 0.33.0/0.35.0 documentation-only
snapshot drift remains recorded separately.

Publication was performed by the user. ModEdit's adoption changes and the local
LaTeX lockfile refresh are left uncommitted and unpushed.
