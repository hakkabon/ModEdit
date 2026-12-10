# Document storage scaling

The document model uses a balanced UTF-16 rope. Each leaf owns at most 4,096
UTF-16 units; internal nodes cache subtree lengths and logical newline counts.
Insertion splits the touched leaf and rejoins the paths, without shifting later
text or rewriting a flat list of line starts. Deleting a range also releases the
removed nodes. CR, LF and CRLF have the same line semantics across leaf boundaries
as within a leaf. Columns and edit ranges remain UTF-16 based, matching TextKit.

This storage is private to ModEdit's document model. It introduces no language-kit
or parser dependency and does not change the document format, undo protocol,
encoding/BOM handling or save-generation rules. The existing document lock still
protects all mutations, metadata queries and snapshot creation.

## Snapshot and slice boundaries

The first whole-text reader after an edit materializes a String in O(n). ASCII
source fills the final UTF-8 String directly; other text uses a contiguous UTF-16
conversion after collecting the requested chunks. The immutable result is cached until the next edit, so preview, saving and language
analysis can share it. A retained save snapshot remains valid across subsequent
edits. Whole-buffer loads already receive a String and reuse that as the initial
cache. `textSnapshot(upTo:)` checks the limit before materializing anything.

`EditorDocument.text(in:)` copies a bounded UTF-16 range without flattening the
whole buffer. Its range must belong to the current document revision, just like
`replaceText`. Parser entry points still consume String snapshots; they have not
been migrated to this slice API. Splitting a surrogate pair is permitted by the
storage layer; conversion to String repairs unpaired UTF-16 units.

## Reproducible measurement

Run the opt-in benchmark in an optimized build:

```sh
MODEDIT_STORAGE_BENCHMARK=1 \
MODEDIT_STORAGE_OUTPUT=/tmp/modedit-storage.json \
swift test -c release --filter DocumentStorageScalingTests
```

The corpus contains approximately 10 and 50 MiB of ASCII source with CRLF lines.
Each position (10% and 90%) has five warmup insert/delete pairs, then 40 measured
pairs; mutation time is the median pair duration divided by two. Snapshot times
measure the first read after editing and the median of nine retained same-revision
snapshots. Equality and line counts are checked outside the timed intervals.
The baseline is ModEdit `bff6276835a578c32a0f6558a02ead6dd9856dc5` with the
same benchmark test added; it uses NSMutableString and the flat LineIndex. The
after run uses this storage increment, with the same corpus and timing boundaries.

These are local model timings, not end-to-end keystroke measurements or portable
performance guarantees. The artifacts record host details and raw nanoseconds.

## Results (2026-12-08)

Times below are **before → after**, in milliseconds, from one paired local
campaign. Model load means initializing storage from an already decoded String,
not reading a file from disk.

| Corpus | Edit position | Mutation median | First snapshot | Model load |
|---|---:|---:|---:|---:|
| 10 MiB | 10% | 0.895 → 0.010 | 5.876 → 3.397 | 14.658 → 49.896 |
| 10 MiB | 90% | 0.039 → 0.010 | 2.190 → 3.048 | 10.341 → 36.716 |
| 50 MiB | 10% | 4.910 → 0.011 | 29.599 → 16.572 | 78.636 → 232.848 |
| 50 MiB | 90% | 0.305 → 0.011 | 10.466 → 17.893 | 55.819 → 202.556 |

Same-revision snapshot medians fell from 2.18–30.29 ms to 0.431–0.477 µs.
These reads now share the cached String. Mutation latency remains around
0.010–0.011 ms at both tested file sizes and positions. Initial model construction
is slower (roughly three to four times here), and cold snapshots remain linear;
the 90% cases are slower than the contiguous baseline. This is a tradeoff for
cheap subsequent edits and repeated reads, not a universal speedup.

[Raw baseline](Measurements/DocumentStorageBefore.json) ·
[Raw final run](Measurements/DocumentStorageAfter.json).

## Live editing check

```sh
MODEDIT_BENCHMARK=1 swift test -c release --filter measureWindowEditingLoop
```

This existing test opens approximately 64 KiB LaTeX and Markdown documents, then
sends 20 bursts of three key events with Problems and preview visible. It checks
source text, revision ordering and final preview content while timing native draw,
Problems and preview presentation. The downstream stages include their normal
debounce intervals. This is a current-version integration measurement; no paired
window baseline was collected in this storage campaign, so it cannot establish an
end-to-end speedup from the rope alone.


Final run: all 180 dispatched edits were drawn, with 20 downstream presentations
per fixture after the normal debounce coalescing. All revision/content checks
passed. Times are **median / p95**, in milliseconds.

| Fixture | Source draw | Problems | Preview |
|---|---:|---:|---:|
| tex at 10% | 22.9 / 25.9 | 243.5 / 254.5 | 380.1 / 392.4 |
| tex at 90% | 23.4 / 33.0 | 260.6 / 283.1 | 393.1 / 447.4 |
| md at 50% | 17.1 / 25.6 | 289.3 / 306.7 | 430.4 / 459.8 |

[Raw window measurements](Measurements/EditingLoopAfter.json).

## Correctness checks

The full editor suite passed all 386 tests. The storage tests compare hundreds of random UTF-16 edits, line lookups and bounded
reads with a flat reference. They include CRLF and surrogate pairs split across
chunks, repeated front insertions, tree balance, complete deletion and immutable
save snapshots. The complete editor suite also exercises concurrent saves, undo,
rendered editing, diagnostics and preview in real windows.

## Remaining scaling work

TextKit still owns its own NSTextStorage and can move suffix bytes on insertion.
Highlighting, projection, language analysis and web preview have separate costs.
The rope adds node/chunk metadata and UTF-16 storage alongside the cached String
and TextKit buffer; peak memory has not yet been profiled.
The model benchmark is ASCII-only; Unicode correctness is covered by differential tests, but its large-file conversion cost
still needs a separate performance campaign. Building a rope and flattening its
chunks can cost more than the old contiguous storage on cold
operations. Preview/rendered-editing caps therefore stay unchanged.

The next decisions should follow end-to-end and memory profiles: migrate a proven
parser path to revision-bound slices if snapshot creation dominates, and address
TextKit storage only if native insertion/layout dominates. A rope in the model
alone does not make the complete editing loop logarithmic.

## Follow-up: measured projection work

The next campaign compared current parser, snapshot and native storage costs,
then optimized substitution metadata and localized presentation queries in the
shared core. See [projection profiling and results](ProjectionPerformance.md)
for the fixtures, raw measurements, Unicode checks and remaining memory tradeoff.
