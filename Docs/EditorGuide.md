# ModEdit editor guide

## Language Services

The toolbar’s information-circle button opens **Language Services** for the selected language, including its editing profile, available commands, and reasons for unavailable services. It is available even without a preview or inspector. See [the service guide and provider contract](LanguageServices.md) for feedback behavior and the worked Pascal example.

## Features

* Document-based app (open, save, save a copy, revert, autosave) built on an
  `NSDocument` shell that hosts the SwiftUI editor. Saves are reported as
  successful only after the file write actually completes.
* TextKit-backed `NSTextView` editor with find bar, undo/redo and **all automatic
  text "corrections" disabled** (smart quotes, dashes, replacement), because this
  is a source editor.
* Adaptive **line-number gutter** with a distinct background, plus synchronized
  current-line highlighting in the gutter and editor. A
  soft-wrapped logical line is numbered once; its continuation rows stay blank,
  and the current-line highlight spans every visual fragment. The bottom status
  bar shows the one-based cursor position, active text format, tab size and a
  high-contrast clean/dirty document indicator.
* **Syntax colouring** for Markdown, LaTeX and HTML: debounced, incremental
  (only the edited lines and only those bytes are copied), chunked on load so
  large files do not freeze the UI, state-aware for multiline Markdown fences
  and HTML tags/comments, and safe with input methods
  (Japanese/Chinese/Korean composition).
* **Rendered editing** for Markdown and LaTeX (toolbar and status-bar toggle): markup
  outside the caret line is collapsed in place, headings and emphasis are styled,
  and the caret line stays literal source. Display-only content uses glyph
  substitution: entities and escapes show their decoded character, bullets use
  `•`, thematic breaks use a rule, and inline-code delimiters disappear.
  Standalone local and `data:` images are drawn over their source line as
  attachments, while inline images keep their alt text. If the editor font lacks
  a display glyph, Core Text selects a fallback font rather than drawing a blank
  box. The source in `NSTextStorage` is unchanged, so offsets, find, undo and
  saving behave exactly as in source mode, and the caret moves through display
  positions across collapsed markup. Edits reuse unchanged projection blocks;
  LaTeX documents above 512 KB stay in source mode.
* **Live preview** (WebKit) that keeps its scroll position while you type. For
  Markdown it follows the caret's source line, and scrolling the preview reveals
  the matching block in the editor without moving the caret. Documents above
  5 MB show a notice instead of being copied and rendered:
  * *Markdown* — setext and ATX headings, paragraphs, nested and task lists,
    block quotes, tables, fenced code, `**bold**`, `*italic*`, `~~struck~~`,
    `` `code` `` and links (including URLs with balanced parentheses such as
    `/wiki/Foo_(bar)`). Local images resolve against the document's directory
    and `data:image` payloads work in any document; remote and unsafe image
    destinations keep their alt text.
  * *LaTeX* — `\section`, `\textbf`, `\emph`, math with Greek letters and
    operators (`\alpha` → α), super/subscripts (`x^2`, `x_{i}`), and simple
    fractions. Preview and rendered editing use the independently versioned [LaTeX-LanguageKit](https://github.com/hakkabon/LaTeX-LanguageKit)
    syntax tree. The caret line shows editable source. The Problems pane offers
    insertions for missing group, math, and environment delimiters.
  * *HTML* — your page as written, with scripts, frames and remote loads
    disabled by the preview policy. Local images, styles and fonts resolve
    against the document's directory.
* **Preview export** (File > Export as HTML… / Export as PDF…): renders the
  same page as the live preview and writes it through a save panel. HTML keeps
  the preview's escaped body and, for user HTML documents, the injected
  Content-Security-Policy; local images, fonts and stylesheets are embedded as
  `data:` URLs so the file stands alone. PDF runs an offscreen WebKit view with
  the same no-JavaScript, non-persistent and navigation-restricted
  configuration, then paginates the rendered page onto Letter, A4 or Legal
  paper with None/Narrow/Standard/Wide margins. DOT graphs export through the
  same HTML/PDF path, and the iPad prototype can export its native graph too.
  Export follows the same 5 MB source cap; DOT keeps its 65,536-unit preview
  limit.
* **Encoding-faithful I/O**: UTF-8 (with/without BOM), UTF-16 little- and
  big-endian (with BOM, plus unambiguous BOM-less ASCII/Latin text), and
  detected legacy encodings are written back with the same encoding. UTF-16
  byte order and the presence or absence of a BOM are preserved, so saving
  never silently replaces characters or changes the file's byte layout.
* Light/dark mode aware: `EditorTheme` has explicit light and dark palettes for
  text, syntax, gutter and current-line colours; preview pages use
  `color-scheme` so they follow the system appearance too.
* **App-wide editor settings** (Settings…, <kbd>Cmd</kbd>-<kbd>,</kbd>):
  System, Light or Dark appearance; System Monospaced, Menlo or Monaco font;
  10–24 pt text; and a soft-wrap toggle that is also available as
  View > Soft Wrap. Every open editor updates immediately, rendered-editing
  text uses the chosen family and scales headings from the chosen size, and the
  one versioned settings blob is restored on launch. Invalid or corrupt values
  fall back to the defaults.
* Experimental **PL/0 language workbench**: native `.pl0` documents, incremental
  UTF-16 tokenization and reference LL parsing with identity reuse, robust error
  recovery, a parser-neutral CST with source/missing/skipped terminals,
  a combined Syntax view, reuse metrics and source-editor
  visualization of diagnostics and repairs. A deterministic formatter and
  bounded bytecode VM turn the workbench into a small executable PL/0 IDE.

## iPad prototype

A native Markdown and DOT editor for iPadOS 17 is available in [iPad](../iPad/README.md).
It uses a UIKit document browser/source editor with shared language services,
Markdown diagnostics and repair undo/redo, a rendered Markdown preview, and
Swift-Layout graph output. DOT can be exported as HTML or vector PDF.
See [Markdown adoption](iPadMarkdown.md) for the supported profile.

## Requirements

* macOS 13 or newer
* Swift 6.1 / Xcode 16.3 or newer
* No third-party UI frameworks. Runtime libraries are pinned SwiftPM packages
  from the hakkabon ecosystem, plus `swift-markdown` 0.6.0 and its `swift-cmark`
  0.9.0 parser. The external pair is pinned exactly because `swift-markdown`
  0.7.x requires Swift 6.2; ModEdit builds with Swift 6.1.

## Build, run, test

```sh
swift build
swift test                      # desktop tests require AppKit/SwiftUI/WebKit

scripts/make-app.sh             # builds .build/.../ModEdit.app (debug)
scripts/make-app.sh release     # release build
scripts/package-release.sh      # release .app + dist/ModEdit-<version>-macos.zip
scripts/version.sh check        # verify Version.json and generated metadata agree
scripts/verify-ecosystem-versions.sh  # check tag graph and dependency pins
scripts/verify-clean-checkout.sh      # pre-release build in a temporary copy
open "$(swift build --show-bin-path)/ModEdit.app"
```

The current source is verified with `swift build` and `swift test` (the full
editor test suite; the PL/0 language package maintains its own conformance
suite) using Swift 6.1.2 and the macOS 15.5 SDK. CI builds and tests both debug and
release, packages the release app, and uploads the zip as an artifact on every
push and pull request. The large-file benchmark suite is skipped by default;
see [Large-file benchmark](#large-file-benchmark).

Why a script? `swift run` starts a bare executable without an app bundle, so the
document types in `Info.plist` are not registered and Finder cannot open files
with it. `make-app.sh` wraps the binary in a minimal bundle and ad-hoc signs it.
You can also open `Package.swift` in Xcode and run the `ModEdit` scheme.

### LaTeX edit costs

These historical component campaigns informed earlier parser work. They predate
the rope storage adoption; current storage tradeoffs and window measurements are
in [Document storage scaling](DocumentStorageScaling.md).

Run `scripts/benchmark-large-files.sh latex` on macOS to measure a single-character edit in release mode. The fixture repeats accented prose with a reference to one label declared at the start. The benchmark alternates insertion and deletion at 10% and 90% of the source. It discards the first edit and reports the median of the remaining eight at each position.

| Fixture | Edit position | Buffer + line index | Source snapshot | Lexer + CST | Label index + diagnostics | TextKit edit + layout |
|---|---:|---:|---:|---:|---:|---:|
| 64 KiB | 10% | 0.016 ms | 0.012 ms | 22.9 ms | 4.4 ms | 0.21 ms |
| 64 KiB | 90% | 0.007 ms | 0.013 ms | 15.3 ms | 1.7 ms | 0.20 ms |
| 256 KiB | 10% | 0.036 ms | 0.068 ms | 93.2 ms | 17.2 ms | 2.12 ms |
| 256 KiB | 90% | 0.011 ms | 0.063 ms | 76.0 ms | 7.1 ms | 0.34 ms |

Measured on x86_64 macOS 15.7.4 with Swift 6.1.2. The TextKit stage edits a separate text storage and lays out a warm 1,200-UTF-16-unit region. These component measurements exclude UI scheduling, highlighting, rendered projection and preview. End-to-end typing latency needs a separate window-level measurement.

**Decision at the time.** Retain the then-current document buffer for this workload. In a second release run, temporary timing around `lexer.tokenize` measured 74 ms and 89 ms at the two 256 KiB edit positions, even though each edit generated just one token (median). The remaining CST work measured 35 ms and 8 ms. The runs were timed separately, so their medians do not add up across runs.

A follow-up compared Lexer 0.9.1 with a forward cursor for convergence lookup, using the same release benchmark and temporary stage timers in both builds. At 256 KiB, the original lexer indexed 32,773 old tokens on every edit. Building the index took 19.8 ms at the early edit and 21.3 ms at the late edit. Scanning to convergence took about 0.06 ms in both cases. The cursor starts at the restart boundary and advances to the old offset corresponding to each new candidate.

| Fixture | Edit position | Lexer + CST, 0.9.1 | Lexer + CST, forward cursor |
|---|---:|---:|---:|
| 64 KiB | 10% | 26.3 ms | 18.9 ms |
| 64 KiB | 90% | 18.5 ms | 12.9 ms |
| 256 KiB | 10% | 106.2 ms | 83.6 ms |
| 256 KiB | 90% | 84.4 ms | 65.1 ms |

These are per-position medians from one paired run. The baseline also spent 36.6–44.6 ms assembling token and element output at 256 KiB. A subsequent change reserved the token output capacity, relocated suffix items directly into the output arrays, and read the convergence anchor once for the element loop.

The table below compares that change with Lexer commit `b729fa4` on the same workload. Both build orders showed lower medians in all four cases. The figures are from the repeat run, with the optimized build measured first and the baseline second, after other test builds finished.

| Fixture | Edit position | Lexer + CST, b729fa4 | Lexer + CST, revised assembly |
|---|---:|---:|---:|
| 64 KiB | 10% | 18.2 ms | 13.8 ms |
| 64 KiB | 90% | 12.7 ms | 11.5 ms |
| 256 KiB | 10% | 82.6 ms | 59.4 ms |
| 256 KiB | 90% | 60.8 ms | 48.5 ms |

A further comparison against Lexer `08dff57` changed the lookup for the first token to rescan from a linear walk to a binary search over ordered token ends. In one paired release run, the median lexer + CST time for the 90% edit fell from 12.8 to 8.2 ms at 64 KiB and from 54.9 to 38.4 ms at 256 KiB. At the 10% edit, the corresponding times were 14.7 to 13.6 ms and 64.6 to 57.0 ms. The lookup is logarithmic. Assembling the complete output arrays still takes linear work.

The grammar-driven scanner also emits lossless elements (tokens and trivia) in source order. Binary search can find both retained element boundaries, including the end of the array when the converged token is EOF. In one paired release run against Lexer `a8b913b`, the 256 KiB median lexer + CST time fell from 57.3 to 45.3 ms at the 10% edit and from 41.1 to 16.2 ms at the 90% edit. At 64 KiB the corresponding medians fell from 13.7 to 10.8 ms and from 8.8 to 3.3 ms. Scanners opt into this lookup by guaranteeing ordered, nonoverlapping element ranges.

With the published Lexer 0.12.2 (`aec609e`) and LaTeX-LanguageKit 0.1.2 (`26dc517`) pinned in ModEdit, the same release benchmark measured median lexer + CST times of 9.6 ms and 2.9 ms for edits at 10% and 90% of the 64 KiB fixture. At 256 KiB, the corresponding medians were 43.0 ms and 13.6 ms. This run used a clean checkout with GitHub dependencies and the LaTeX line-start restart policy.

### LaTeX section context

The bar above a LaTeX editor shows the section, subsection and subsubsection
containing the top of the visible source. It follows scrolling without moving
the caret or taking keyboard focus. Click a heading in the path to select its
source command, or use **Sections** to jump to any heading in document order.
The Parser Inspector does not need to be open.

This uses the same parsed section nodes as the outline, including starred and
unfinished headings. Comments and verbatim text do not create headings. The bar
works in source and rendered-editing modes, within the existing LaTeX projection
size limit. During an edit, stale navigation ranges are disabled until the new
revision's projection arrives. Its height stays fixed to avoid moving the source
viewport when the active section changes.

### Syntax selection and source folding

In PL/0 and LaTeX source mode, **Edit → Expand Selection** selects the next
enclosing syntax range. Repeat it to grow from a token or group through an
expression, statement, or section. LaTeX sections extend to the next heading of
the same or higher level.

**Edit → Fold Syntax** hides the multiline body of the smallest enclosing
foldable construct, keeping its opening line visible. The ellipsis on that
line unfolds the source when clicked. **Edit → Unfold All** restores every
fold. Folding affects display glyphs, so copy, save and parse still use the
complete source.

Edits and external document replacement clear folds. Navigation into hidden
source reveals it. Rendered editing uses its own projection and clears source
folds when enabled. This initial implementation recomputes syntax ranges when
a selection or fold command runs.

### Recovery quality in the editor

The regular macOS test suite opens document windows and interrupts edits in seven formats. To run just these cases, use:

```sh
swift test -c release --filter 'recoveryQualityAcrossEditorFormats|declarationAndEdgeRepairs|brokenGrammarRuleKeeps|unfinishedMarkdownEmphasis'
```

| Interrupted edit | Expected editor behavior |
|---|---|
| Remove a LaTeX environment closer | Problems offers the matching `\end{align}` at EOF. The source retains the preceding paragraph. |
| Remove both closing delimiters from nested JSON | Problems and the source ghost offer `]}`. Typing `]` leaves only `}` at the new EOF. |
| Remove a closing parenthesis in a PL/0 assignment | The insertion belongs before `end`. Applying it preserves the rest of the statement. |
| Remove a CSS or DOT closing brace | Problems offers the brace at EOF. Applying it and undoing preserves the preceding source. |
| Remove a CSS declaration colon | The repair inserts before the value, preserving the declaration and surrounding rules. |
| Use a directed edge in a DOT `graph` | The repair replaces `->` with `--` at the edge operator. |
| Add an unmatched CSS or DOT closer | The repair deletes only that character. |
| Remove a Grammar definition operator | Problems locates the error on the broken line. The next production keeps its tokens. Typing `::=` clears the diagnostic. |
| Remove the closing Markdown emphasis delimiter | The preview shows literal markup in that paragraph and keeps the following paragraph's emphasis. Retyping the delimiter restores both spans. |

For the suggested insertions, replacements and deletions, the tests invoke the action used by the Problems button, verify the exact resulting source, undo through TextKit, and try the original suggestion against the newer revision. They then finish the edit by typing and check that obsolete diagnostics, suggestions and ghost text clear.

### Window editing latency

Run `scripts/benchmark-large-files.sh editing-loop` in a logged-in macOS session. The release benchmark opens a document window with source editing, Problems and preview visible. It warms the window, scrolls the caret into view, then dispatches 20 bursts of three AppKit key-down events. Each event inserts one character, with a 30 ms sleep between events. Each burst settles before the next begins. The approximately 64 KiB fixtures contain a LaTeX reference to a missing label or a Markdown fence containing an unfinished JSON object.

| Edit position | Source draw median / p95 | Problems median / p95 | Preview median / p95 |
|---|---:|---:|---:|
| LaTeX, 10% | 4.2 / 16.1 ms | 183.2 / 191.5 ms | 363.2 / 373.3 ms |
| LaTeX, 90% | 4.7 / 15.7 ms | 179.4 / 186.3 ms | 361.4 / 373.7 ms |
| Markdown JSON fence, 50% | 16.6 / 19.2 ms | 181.1 / 188.9 ms | 415.5 / 420.1 ms |

Each timestamp starts at dispatch of the key that produced the observed revision. Source time ends when AppKit finishes drawing a visible rectangle containing the typed glyph. Problems time ends when the open SwiftUI pane observes the matching analysis revision. Preview time ends when WebKit's rendered DOM text contains the matching edit marker, polled at 10 ms intervals. These software endpoints exclude keyboard hardware and display scan-out. The preview marker can be outside the WebKit viewport.

In this run every key produced a source draw. Problems and preview each presented the last revision of every burst, yielding 60 source samples and 20 samples for each downstream stage per fixture. The reported p95 uses nearest rank. The downstream times include the normal 120 ms diagnostics and 250 ms preview debounce intervals. The benchmark checks revision order, and the live-preview regression suite also releases an older render after a newer page has loaded to check that the newer page stays in place.

### Large-file benchmark

The benchmark is deliberately separate from the normal test run:

```sh
scripts/benchmark-large-files.sh
# equivalent to:
# MODEDIT_BENCHMARK=1 swift test -c release --filter LargeFileBenchmark
```

It builds 10 MB and 50 MB Markdown files (headings, emphasis, links and fenced
code) and measures load + line index construction, cursor lookup, edits at the
end and in the middle, save snapshots, UTF-8 encoding, a dirty-line highlight
near the end (cold and after checkpoints), the last 50k local highlight chunk,
and a complete line-aligned highlight pass. Results from the development
machine (release build, x86_64):

| Operation | 10 MB | 50 MB |
|-----------|------:|------:|
| Load + line index | 17–20 ms | 79–98 ms |
| Line/column lookup | < 2 µs | < 2 µs |
| Append edit | 0.001 ms | 0.001 ms |
| Middle one-character edit | 0.08–0.09 ms | 0.52–0.75 ms |
| Save snapshot | 5–7 ms | 28–34 ms |
| UTF-8 encode | 5–8 ms | 27–32 ms |
| Dirty-line Markdown highlight | 22–27 ms | 101–127 ms |
| Dirty-line highlight after checkpoints | 0.14–0.31 ms | 0.16–0.20 ms |
| Last 50k local highlight chunk | 36–43 ms | 115–138 ms |
| Full line-aligned highlight pass | 3.1–4.1 s | 15.9–18.5 s |

The important part is not the absolute numbers (they vary by machine) but the
shape: edits and lookups stay flat, and the remaining growth is proportional to
the bytes that genuinely have to be copied or scanned. The full pass is linear
(it carries Markdown/HTML state across chunks instead of re-scanning the prefix
per chunk); the remaining cost is applying attributes to every matched range
(several per dense prose line). It runs in cancellable chunks and yields between
them, so the document is editable while it colours in.

The first dirty-line pass after a fresh load still has to recover Markdown fence
or HTML tag state from the document start. Every full-pass chunk then records a
line-aligned scanner checkpoint, so subsequent passes resume from the nearest
one: on 50 MB the same near-end edit drops from about 115 ms to about 0.2 ms.
Checkpoints are invalidated at and after each edit, keeping the resumed state
consistent with the current text.

### PL/0 parser benchmark

The parser benchmark is also opt-in and always runs with optimization:

```sh
../PL0-LanguageKit/scripts/benchmark-pl0.sh
# equivalent to:
# cd ../PL0-LanguageKit && PL0_BENCHMARK=1 swift test -c release --filter PL0ParserBenchmark
```

It generates programs containing 100, 250 and 500 statements and reports
full lexer, Reference LL, generated SLR(1), Earley, native tree/forest and
near-end incremental-edit timings. Records use a stable `PL0BENCH` prefix and
include milliseconds, nanoseconds per token, reuse counts, trace events and
forest nodes. A representative x86_64 release run produced:

| Statements | Reference LL | SLR(1) | Earley | Incremental SLR | Incremental Earley | Forest nodes |
|-----------:|-------------:|-------:|-------:|----------------:|-------------------:|-------------:|
| 100 | 2.2 ms | 13.7 ms | 116 ms | 0.8 ms | 21 ms | 17,259 |
| 250 | 4.1 ms | 40.7 ms | 737 ms | 1.5 ms | 105 ms | 99,384 |
| 500 | 7.5 ms | 140 ms | 2.78 s | 4.3 ms | 412 ms | 386,259 |

The forest counts deliberately expose the controlled grammar's ambiguous
nullable statement-list shape. A 5,000-statement exploratory run exhausted the
test process, so the published all-engine corpus is bounded at 500 rather than
hiding the scaling problem. This is a measurement target for future forest
compaction and grammar-refactoring experiments.

### PL/0 mutation campaigns

The normal test suite runs deterministic token deletion and insertion matrices
over a controlled corpus, plus 200 seeded random UTF-16 edits. Every mutation
checks parser termination, bounded recovery, LR/Earley recognition agreement,
and incremental-versus-full CST, diagnostics, expectation and semantic recovery
equivalence for all three engines. The published seed is `0xC0FFEE5EED`, making
failures exactly reproducible. Recovery comparisons intentionally exclude token
identity: incremental tokens retain stable IDs while a fresh parse creates new
ones.

## Architecture

```
PL0-LanguageKit package (platform-neutral library)
┌──────────────────────────────────────────────────────────────────────────┐
│ SourceSnapshot/Edit (versioned UTF-16 ranges)                            │
│ Incremental PL0Lexer → stable PL0Token[] + lexical diagnostics/metrics  │
│ Incremental Reference LL · generated SLR(1) · Earley chart parsers       │
│ Native LR trees · Earley packed forests · traces · parser-neutral CST    │
│ Grammar Workbench JSON-lines session · watched grammar hot reload        │
│ Comment-preserving formatter · lexical-scope compiler · bounded stack VM │
│ Versioned LSP adapter → diagnostics/completion/definition/semantic tokens │
└──────────────────────────────────────────────────────────────────────────┘
                │
                ▼
ModEditApp (executable)           thin: @main calls ModEditApplication.run()
        │
        ▼  AppKit application + document shell
ModEditCore (library)
┌──────────────────────────────────────────────────────────────────────────┐
│ App           ModEditApplication (NSApplicationDelegate, menu)           │
│               ModEditDocument (NSDocument: read/write/save completion)    │
│               ModEditWindowController (window, toolbar, SwiftUI hosting) │
│ UI            EditorRootView ─ EditorTextView (NSTextView) ─ PreviewPane │
│                       └ PL0WorkbenchPane (Syntax/Compare/Trace/Output)   │
│                         └ PL0WorkbenchAdapter (snapshot/result boundary)  │
│                 status bar       └ LineNumberRulerView       (WKWebView) │
│                    │                  │  ▲ edits           (WKWebView)    │
│ Model         EditorPreferences (persisted appearance/font/wrap)         │
│               EditorModel (@MainActor, @Published revision/format)       │
│                    │ writes through                                       │
│               EditorDocument (locked mutable text; atomic snapshots)      │
│                 └ LineIndex (shared, incrementally updated line starts)  │
│ IO            TextIO (decode/encode, BOM, encoding detection)            │
│                                                                          │
│ Formats       DocumentFormat ── FormatRegistry (immutable, injected)     │
│                 • id, content types                                      │
│                 • highlightRules + optional StatefulScanner              │
│                 • makePreviewRenderer()                                  │
│               FormatPreferenceStore (explicit choice per file URL)       │
│ Highlighting  Tokenizer → Token(range, kind)   (pure, platform-neutral)  │
│               MarkdownScanner / HTMLScanner (scanner protocol)           │
│               EditorTheme: TokenKind → fonts/colours (AppKit)            │
│               StorageHighlighter: applies tokens to NSTextStorage        │
│               DirtyRange: accumulates pending edits for debouncing       │
│ Preview       PreviewRenderer → RenderedHTML / kit LaTeXHTML → PreviewPage   │
│ Export        PreviewExport → HTMLResourceEmbedder / PDF exporter        │
│               DOTRendering → shared SVG/PDF in Swift-Layout          │
└──────────────────────────────────────────────────────────────────────────┘
```

Data flow while typing:

1. `NSTextView` edits its text storage.
2. The storage delegate reports the edit → `DirtyRange` accumulates it → after an
   80 ms debounce `StorageHighlighter` re-colours **only the touched lines**.
   The tokenizer works on `NSTextStorage.mutableString` and copies only the
   dirty-line substring; stateful scanners search for candidate delimiters with
   a chunked `memchr` scan instead of materialising a line string per line. The
   Markdown/HTML state is resumed from the nearest cached checkpoint and every
   edit invalidates the checkpoints at and after it.
3. The storage delegate applies only the replacement range to the document's
   locked UTF-16 rope, increments a cheap published revision, and tells
   `ModEditDocument` about the change so autosave and the edited indicator see it.
4. SwiftUI re-evaluates `EditorRootView`; after a 250 ms debounce `PreviewPane`
   takes one immutable snapshot on the main actor, renders the HTML on a detached
   task, skips identical output, and restores the scroll position. Fast typing
   therefore does not copy the complete file for every keystroke. The document
   directory is forwarded as the web view's base URL, and a Save As reloads even
   unchanged HTML so relative resources re-resolve. Documents over 5 MB are not
   copied at all; the preview shows a size notice.
5. Selection changes update the status bar's one-based `line:column` location.
   A successful write records the exact saved generation; the document becomes
   clean only when no newer edit exists.

Navigation uses one cached UTF-16 line-start index owned by the document. Both
the status bar and the gutter query it, so they cannot disagree. The index is
updated incrementally on every edit: only the edited line window is rescanned,
later starts are shifted by the edit delta, and line/column lookup is binary
search rather than a scan from the beginning. The gutter still asks the layout
manager only for visible line fragments.

The PL/0 workbench is a visualization client. `PL0WorkbenchAdapter` is its only
language-service boundary: it sends versioned snapshots to `PL0-LanguageKit`
and projects recognition summaries for SwiftUI. Lexing, parsing, recovery,
semantic analysis, compilation, execution and engine comparison remain owned
by the language kit and parser packages; ModEdit owns no parser state machine.

### RenderedText projection

Open **Parser Inspector** while editing Markdown or LaTeX to see **Projection &
Recovery** beside the editor. It shows the UTF-16 source range parsed on the
last update, the blocks it intersects, and active provider repairs. Click a
block or repair to reveal its source location. Move the caret to inspect its
projected offset, or enter a display offset to navigate back to source. LaTeX
currently projects one document block and reports reused syntax nodes separately.

ModEdit retains the `RenderedText` import for existing clients. Markdown-LanguageKit provides
the independent `RenderedTextCore` model and the `MarkdownLanguage` renderer.
The renderer wraps swift-markdown and projects a document into display runs that
tile the source exactly: hidden markup becomes a zero-width run, and
`SourceDisplayMap` maps UTF-16 source offsets to display offsets with leading
and trailing affinity. Blocks carry content-derived IDs, so an edit can reuse
unchanged blocks. A direct inline parser handles isolated prose edits, including
unfinished strong, code, and bracket delimiters. Other edits restart CommonMark
at a cached top-level boundary and check the next unchanged paragraph or heading
for convergence. An open container may require parsing to EOF. Documents with
possible reference definitions use a full pass so link destinations stay current.
The source/display map is rebuilt after each edit. The projection handles
headings, paragraphs, lists, quotes, code, tables, HTML blocks, inline markup,
entities and hard/soft breaks.

`RenderedEditorPresentation` adapts that projection to the editor. It marks the
runs intersecting the caret line as raw and every zero-width run elsewhere as
collapsed, and it moves the caret by display position outside the caret line.
`RenderedEditorStyler` keeps collapsed characters in storage but clears their
colour and applies a per-character negative kern, reducing their advance to zero
without changing line height. Text edits call `MarkdownRenderedText.apply` so
changed blocks are queued for restyling, while selection changes restyle just the
old and new caret lines.

Display-only runs do not change storage either. The coordinator's
`NSLayoutManager` delegate replaces source glyphs with the projection's display
glyphs and marks surplus source slots as null glyphs, so `&amp;` renders as one
cell containing `&`, a bullet source marker renders as `•`, and layout width
matches the source↔display map. Unsupported glyphs, line breaks and substitutions
longer than their source range keep the source spelling. When the editor font
has no glyph for a display character, `RenderedEditorStyler` asks Core Text for
a fallback font and applies it only to that substitution; `LastResort` is
rejected so an unmapped character never becomes a blank box. The WebKit preview
consumes the same projection through `RenderedHTML`; `MarkdownHTML` is a thin
adapter that owns escaping and the preview page's safety rules, not a second
Markdown parser. When the document has a directory, the preview emits local
images as `<img>` elements and lets the web view resolve them against that
directory; otherwise images remain alt text.

Standalone Markdown images are presentation attachments rather than a second
text buffer. `RenderedEditorImageCache` resolves relative destinations against
the document directory, accepts local files and `data:image` payloads, rejects
remote schemes and files over 32 MB, and caches decoded images. The coordinator
clears the source line's colour, reserves its height with a paragraph style, and
`EditorNSTextView` paints the scaled image (at most the available width and
320 pt high) after AppKit draws the text. Moving the caret onto the line removes
the attachment so the literal `![alt](path)` source is editable again. Inline
images and standalone images that cannot be resolved keep their alt text.

### Unified language providers

`FormatRegistry.standard` is provider-first. PL/0 enters as the external
`PL0Provider` exported by its language kit, while HTML, Markdown, LaTeX, and
plain text remain permanent bundled providers backed by ModEdit's scanners and
preview renderers. The status-bar picker enumerates the same provider interface
for both categories; Uniform Type Identifier and theme mapping remain host
presentation concerns. Every provider also conforms to Language-Tooling's
consumer-facing provider/session API. Bundled scanners project their native
spans as disjoint semantic tokens, while PL/0 delegates to its language-kit
session. The neutral lifecycle lives in `LanguageToolingDocument`, so neither
parser packages nor language kits depend on ModEdit.

Permanent distribution policy lives in the parser-free
`ModEdit-Bundled-Languages` package. ModEdit validates its standard registry
against that catalog. JSON, Grammar notation, Graphviz DOT, and CSS are active,
independently owned language kits consumed through the same document lifecycle.
Markdown code-block nodes route JSON, CSS, DOT, Grammar, and PL/0 fences
to their language providers. Inline dollar math in prose routes to LaTeX.
HTML raw-text elements route style sheets to CSS and JSON scripts to JSON.
JavaScript script bodies have region coordinates and plain-text tooling.
Each document tracks island identities across revisions. Editing surrounding
prose relocates cached child diagnostics and repairs into host coordinates.

### Grammar authoring with examples

Open a BNF or EBNF grammar and show Preview. **Grammar examples** appears
below the railroad diagrams. Load an examples JSON corpus or add examples,
choose whether each input should be accepted, and edit the grammar normally.
Checks update after editing. Select an example to inspect its outcome or
accepted parse tree. Broken grammar drafts show diagnostics instead of
results from an earlier source revision.

Grammar files use the ordinary document Save command. **Save…** in Grammar
examples saves the example corpus separately and detects external file changes.
The corpus stays available when Preview is hidden and shown again.

The [FeatureFlags trial](../Examples/FeatureFlags/README.md) includes five positive
and negative examples plus two broken drafts and a cross-consumer verification
script. Grammar-LanguageKit owns the shared check, which uses Grammar's parser,
Lexer's grammar-driven scanner, and LR-Parsing's native LALR runtime with
recovery disabled. ModEdit supplies the editing controls.

### Live DOT preview

Open a `.dot` or `.gv` file and use the Preview toolbar button to show or hide
the graph. Click a node to reveal its declaration or first reference in the
source. While an edit leaves the graph incomplete, the last drawable graph
stays visible and Problems shows diagnostics for the current text.

The preview uses Swift-Layout for flat directed and undirected graphs with
standalone nodes, chained edges, loops, and plain-text node and edge labels.
It recognizes `rankdir=LR` and uses a top-to-bottom layout by default. Other
styling attributes do not affect the preview. Clusters, subgraphs, ports,
HTML-like IDs and labels, and concatenated strings are outside the preview
subset. The preview accepts up to 65,536 UTF-16 units, 200 nodes, and 400 edges.

### Cross-front-end experiment conformance

`scripts/verify-cross-frontend-experiments.sh` runs the same accepted and
recovery PL/0 corpus through three separate executables: ModEdit's headless
adapter, Grammar-REPL, and Grammar-Workbench. Each emits the shared
`PL0FrontendExperimentReport` schema. The final comparison ignores timing and
front-end labels but requires identical grammar fingerprints, engine paths,
token evidence, diagnostics, recovery edits, parse status, and syntax
fingerprints. A mismatch exits nonzero and names the first divergent case.

The same script now also runs the Phase-16 product campaign through all three
executables and compares their host-independent evidence fingerprints. Run a
single ModEdit report with:

```sh
swift run modedit-experiment product-campaign modedit-product.json
```

## Formats

The [tested capability matrix](Capabilities.md) lists every registered format, preview, hybrid editing mode, and provider service. PL/0's workbench is an inspector, not a rendered preview.

The format is chosen from the file's type on open and can be changed from the
status-bar picker (which also lets you pick a format for a new, untitled
document). An explicit choice is remembered for that file's URL and wins over
the extension when it is reopened; unknown or removed formats are ignored.
XML and YAML open as plain text. JSON uses the bundled JSON LanguageKit.

> `UTType.markdown` only exists in the macOS 27 SDK, so Markdown is imported by
> identifier (`UTType(importedAs:)`) and declared in `Info.plist`.

## The preview

Previewed files are *untrusted input*, so the preview is hardened:

* the web view runs with **JavaScript disabled** and a **non-persistent data
  store**, so previews leave no cookies or cache behind;
* **navigation is blocked** — only the initial in-memory load is allowed.
  Clicked `http`, `https` and `mailto` links open in your browser or mail client;
  every other scheme and every document-initiated navigation (redirect, form,
  frame) is cancelled. Link previews and back/forward gestures are disabled;
* all text is **HTML-escaped** before markup is added; raw HTML in a Markdown or
  LaTeX file is shown as text;
* Markdown is parsed by `swift-markdown` and projected once into `RenderedText`
  blocks and runs; destinations are escaped before insertion, so emphasis cannot
  rewrite a URL. Only `http`, `https` and `mailto` become links; `javascript:`,
  `data:` and `file:` link destinations stay plain text. Image sources are
  limited to `data:image` payloads and local files in documents that have a
  directory; remote and unsafe image sources keep their alt text;
* generated pages and user HTML files carry the same **Content-Security-Policy**:
  no scripts, frames, objects, forms or connections, and no remote loads.
  `data:` and local `file:` subresources are allowed for styles, images, fonts
  and media so relative document assets load. The policy is injected into a user
  document's `<head>`, after `<html>`, after a doctype, or before a fragment.

Earlier versions inserted LaTeX source into the page unescaped (so a `.tex` file
containing `<script>` would execute it) and parsed Markdown links with a regular
expression that mishandled URLs containing `*` or parentheses.

Rendering is kept off the main actor: after the debounce the pane snapshots the
document on the main actor, the format's renderer transforms it on a detached
task, and only the finished HTML returns to the main actor for the `WKWebView`
load and scroll restoration. A superseded render is cancelled, and identical
output is skipped before the web view is touched.

The page is loaded with the document's directory as the `WKWebView` base URL.
Markdown emits local images only when such a directory exists, and user HTML
files can load relative stylesheets, images and fonts next to the file. Untitled
documents keep a `nil` base URL, so relative resources stay inert. The directory
is published by `EditorModel`, so Save As both re-renders and reloads the page
even when the HTML itself is unchanged.

Markdown previews also carry one-based `data-source-line` anchors on headings,
paragraphs, lists and their items, block quotes, tables, thematic breaks and
fenced code. They are emitted only by the trusted `RenderedHTML` projection when
`MarkdownHTML.render(..., sourceAnchors: true)` is called, and only Markdown
opts into scroll synchronisation, so anchors in untrusted user HTML are never
interpreted as source positions. After each load the pane injects a small scroll
bridge (page JavaScript stays disabled; app-injected scripts still run), applies
the caret's line, and debounces user scrolling back into an editor reveal. The
preview never moves the caret, and programmatic caret-following scrolls are
suppressed so they cannot feed back as user scrolls.

## PL/0 parsing workbench

Open [`PL0-LanguageKit/Examples/squares.pl0`](../../PL0-LanguageKit/Examples/squares.pl0), choose **PL/0** in the
status-bar format menu, or press the **Parsing Workbench** toolbar button from
any document. The toolbar button selects PL/0 when necessary; once PL/0 is
active it toggles the right-hand workbench.

The workbench is built around a deliberately small parser vertical slice:

* `PL0Language` is supplied by the separate, platform-neutral
  `PL0-LanguageKit` package. It does not import AppKit or know about ModEdit.
* `SourceSnapshot` carries a document version, text and optional `SourceEdit`.
  Public ranges use UTF-16, matching TextKit and LSP.
* `PL0LanguageKit` compiles the bundled authoritative `PL0.grammar` resource
  into fingerprinted lexical and production artifacts. Token declarations feed
  `PL0Lexer`; productions feed the generated SLR and Earley engines. Typed token
  and nonterminal bindings are validated at load time, so grammar drift fails
  immediately rather than silently selecting the wrong symbols.
* `PL0Lexer` recognizes classic PL/0 plus `//` and `/* ... */` comments. It emits
  significant parser tokens and a lossless source stream containing whitespace
  and comment trivia. The stateful `PL0IncrementalTokenizer` preserves identities
  in both streams for reusable prefixes and suffixes.
* `PL0Frontend` selects the compatibility recovery parser or adapters over the
  directly linked **LR-Parsing SLR(1)** and **Earley-Parser** engines.
  `PL0ParserProtocol` projects their results into ModEdit's existing immutable
  editor contract. LR emits its package-native reduction tree; Earley exports
  its package-native SPPF through `Parser.ParseForestSnapshot`.
* `PL0LanguageSession` retains lexer and parser caches for one versioned
  document. Successful blocks, statements, conditions, expressions, terms and
  factors can still be reused by the compatibility recovery path. The linked LR
  and Earley adapters currently report stable input prefixes but re-run their
  package engines; native incremental state belongs in those shared packages.
* `ConcreteSyntaxTree` combines grammatical nodes with an ordered concrete
  terminal stream. Terminals are explicitly classified as source, missing
  (inserted) or skipped (deleted), so repairs remain inspectable in the tree.
* `RecoveryModel` exposes ordered events, expected terminals, linked diagnostic
  IDs, insertion/deletion counts and an additive cost. The older `root`,
  `recoveryActions` and `expectations` result properties remain compatibility
  views over these first-class models.
* The reference engine declares deterministic-tree, recovery and expected-token
  capabilities. Diagnostics carry expected terminal sets, while compound
  statements and expressions synchronize past bad tokens so later syntax is
  retained instead of being discarded in a cascade.
* `PL0Formatter` rejects recovered syntax, preserves `//` and `/* ... */`
  comments, emits deterministic two-space indentation and is idempotent.
* `PL0Compiler` lowers the controlled grammar to lexical-addressed bytecode.
  It consumes the shared `PL0SemanticModel` rather than resolving names again,
  and publishes the recovered CST through Compiler's public syntax boundary.
  `PL0VirtualMachine` executes integer arithmetic, conditions, loops, nested
  procedures and recursion with checked arithmetic and an instruction limit.
* `PL0LSPAdapter` is a transport-neutral, multi-document language service. It
  accepts full or ranged LSP changes, rejects stale versions and provides
  parser plus semantic diagnostics, scope-aware completion, definition, hover,
  references, semantic tokens and their standard delta-encoded integer stream.
  Positions are zero-based UTF-16 line/character pairs.
* `GrammarWorkbenchHotReloadSession` speaks Grammar Workbench's published
  schema-1 JSON-lines protocol without linking ModEdit to Workbench packages.
  It retains one document session, sends UTF-16 edits and atomically activates
  valid grammar replacements while keeping the last good revision on failure.
* `PL0EcosystemParserSession` constructs one `Grammar` value and one positioned
  `Lexer.TokenStream`, then runs the linked LL(1), LR(0), SLR, LALR, LR(1),
  Earley, Earley-table SL/EL, CYK and RNGLR packages directly in-process.
* Parsing starts 120 ms after an edit on a detached task. A result is displayed
  only if its version still matches the document revision.

The parser menu switches the three editor-facing engines for the current
document. The **Compare** tab shows their acceptance and metrics side by side,
and can run the ten directly linked ecosystem engines without external setup.
It deliberately reports disagreements rather than coercing them
into the reference result. The **Trace** tab exposes LR shift/reduce/state-stack
events or Earley predict/scan/complete/chart events, including incremental
reuse. **Syntax** shows grammatical nesting with terminal spellings and
recovered leaves inside the tree. Enable **Token stream** to show a resizable
column alongside it. Selecting a node highlights its token span, selecting a
token reveals its tree leaf, and moving the caret updates both columns without
taking editor focus. Missing and skipped leaves retain their recovery markers.
Semantics shows lexical
scopes, declarations, levels and slots. The header reports snapshot
version, token count, scanned UTF-16 length, lexer reuse, parser node/token reuse
and lexer+parser time.

### Grammar Workbench hot reload

Build `grammar-workbench-service`, then launch ModEdit with these environment
variables (absolute paths are recommended):

```sh
MODEDIT_GRAMMAR_WORKBENCH_SERVICE=/path/to/grammar-workbench-service \
swift run ModEdit
```

The bundled language-kit grammar is used automatically. Set
`MODEDIT_PL0_GRAMMAR=/path/to/experimental.grammar` only when deliberately
testing a grammar override. The Grammar WB tab then reports whether the external
grammar fingerprint still matches the native parser artifact.

The **Grammar WB** tab reports connection state, grammar and document
revisions, parse status, token count and diagnostics. ModEdit polls the grammar
file's modification date twice per second. A saved change triggers
`sessionReplaceGrammar`; Grammar Workbench recompiles the grammar and reanalyzes
the retained PL/0 document. Invalid replacements are reported but do not replace
the active grammar. Editor changes are sent through `documentChange` as
revisioned UTF-16 edits. **Reload Now** is available for an explicit refresh.

### Actual ecosystem parser engines

Open the **Compare** tab and choose **Compare Engines**. Each row reports
acceptance, derivation count, available forest-node count, ambiguity and
production-identity evidence. The run is revision-bound: editing the document
clears it, and a late result for an older revision is discarded.

ModEdit uses the same compatible released dependency set as Grammar-REPL.
SwiftPM resolves one shared identity for Grammar, Parser and Lexer, while the
PL/0 adapter converts its authoritative artifact and UTF-16 token positions to
the ecosystem contracts.
See [Ecosystem Parser Integration](../../PL0-LanguageKit/Docs/EcosystemParserIntegration.md).

The authoritative grammar is
[PL0.grammar](../../PL0-LanguageKit/Sources/PL0Language/Resources/PL0.grammar), compiled as a SwiftPM
resource and validated as 43 productions, 29 terminals and 18 typed
nonterminals. `PL0LanguageKit.compile` can load an experimental revision; the
generated SLR and Earley parser types accept that kit directly. Parse results
retain the grammar artifact identity, and experiment export rejects a result
paired with a different grammar fingerprint.

See [PL/0 Single-Source Language Kit](../../PL0-LanguageKit/Docs/PL0LanguageKit.md) for the artifact
model, validation rules, custom-kit API and lossless-token design.

The source editor projects the current result directly onto the text: errors and
warnings are underlined, missing tokens receive an orange insertion marker, and
skipped tokens are tinted and struck through. These are TextKit temporary
attributes, not document attributes, so they never affect undo, syntax colours
or saved bytes. Click the problem count in the status bar to open the Problems
pane below the editor for diagnostics and suggested fixes. Clicking a problem
or an inspector token reveals and selects its UTF-16 range in the editor.
Every visualization is tagged with its document version; edits remove the old
markers immediately and late parser results are rejected.

**Edit → Format Document** is available when the current language provider
supports formatting. It replaces the source through the live text view, so
the edit is undoable. **Run** compiles and executes on a detached task.
The **Output** tab reports global values, instruction count, maximum
operand-stack depth and a source-linked bytecode listing. Syntax/semantic
failures, division by zero, integer overflow and the instruction safety limit
are displayed as controlled failures rather than crashing or blocking the UI.

For an edit, tokenization keeps tokens strictly before a safe token boundary,
then scans from that boundary until a newly produced token aligns with the
unchanged old suffix. Remaining tokens retain their identities while their
ranges and line/column locations are relocated. Edits carry the version they
apply to; if UI debouncing skips an intermediate revision, the session performs
a safe full scan. Tests compare every result in multi-edit sequences with a
fresh full tokenization, including token-boundary merging, newline relocation,
invalid characters and unterminated block comments.

Parser cache entries are keyed by grammar rule and the first stable token ID.
Reuse requires an exact match for every consumed token ID and the following
lookahead token ID. A reused subtree keeps its syntax identity and all of its
ranges are relocated when an earlier edit changes source offsets. Regions that
produced a diagnostic, recovery action or expectation are deliberately not
cached, so malformed input is parsed and recovered again instead of preserving
stale errors. If document versions skip, full tokenization also clears the
parser cache, so reuse safely falls back to zero. The program root and any
invalidated ancestor paths are rebuilt on every edit.

The reference-parser test corpus covers every controlled grammar production,
direct-parser/frontend equivalence, expected terminals, missing-token insertion,
garbage deletion, recovery that preserves later statements, and bounded
termination across malformed fragment combinations. It is intended to be the
correctness oracle for the other parser implementations, not the eventual
high-performance parser.

```ebnf
program     = block "." ;
block       = [ "const" ident "=" number { "," ident "=" number } ";" ]
              [ "var" ident { "," ident } ";" ]
              { "procedure" ident ";" block ";" } statement ;
statement   = ident ":=" expression | "call" ident
            | "begin" statement { ";" statement } "end"
            | "if" condition "then" statement
            | "while" condition "do" statement | empty ;
condition   = "odd" expression | expression relation expression ;
expression  = [ "+" | "-" ] term { ( "+" | "-" ) term } ;
term        = factor { ( "*" | "/" ) factor } ;
factor      = ident | number | "(" expression ")" ;
relation    = "=" | "#" | "<" | "<=" | ">" | ">=" ;
```

## Language experiment protocol

`LanguageExperimentProtocol` is a standalone Swift library target containing
the versioned, transport-neutral integration contract for ModEdit,
Grammar-REPL, Grammar-Workbench, parser engines, language servers and compiler
experiments. It deliberately has no dependency on PL/0, AppKit, or any parser
implementation.

Schema version 1 records:

* exact document revision, full source, coordinate space and FNV-1a fingerprint;
* grammar artifact identity, revision, notation, normal form and optional
  normalized-to-source production provenance;
* stable token identities, spelling, channel and source ranges;
* requested and effective parser engines, including an explicit fallback reason;
* completed/limited/cancelled/failed operation disposition and semantic parse status;
* diagnostics and ordered recovery edits with costs and diagnostic links;
* separate token, parser-state, syntax, chart, forest and semantic reuse dimensions;
* typed measurements and a syntax fingerprint; and
* deterministic, schema-checked JSON experiment bundles containing one engine
  comparison or an entire edit sequence.

The PL/0 adapter is in
`../PL0-LanguageKit/Sources/PL0Language/PL0ExperimentContract.swift`. It projects existing
`ParseResult` values without changing the parser API. In particular, malformed
LR or Earley input is recorded as a request for that engine whose effective
result came from reference LL recovery; recovery is not incorrectly attributed
to the requested recognizer.

```swift
import LanguageExperimentProtocol
import PL0Language

let source = SourceSnapshot(version: 1, text: "begin call p end.")
let result = PL0Frontend(engine: .generatedLR).parse(source)
let run = try result.experimentRun(
    snapshot: source,
    documentURI: "file:///experiment.pl0")
let bundle = try PL0ExperimentContract.bundle(
    id: "pl0-first-run", title: "PL/0 parser experiment", runs: [run])
let json = try bundle.json()
```

See [Language Experiment Protocol](../../PL0-LanguageKit/Docs/LanguageExperimentProtocol.md) for the
field model, invariants and ecosystem adoption path.

## Unified experimental front end

PL/0 editor analysis, parser comparison, formatting, compilation, and LSP
features now share `PL0Frontend`. Its `prepare(_:)` operation creates one
immutable `PL0PreparedFrontend` containing the versioned source, tokenization,
parser input, grammar fingerprint, and lexer measurements. Local engines and
the directly linked Grammar/Parser ecosystem consume that prepared value
without independently reconstructing the input.

`PL0LanguageSession` retains the prepared value produced by incremental editor
analysis. The **Compare Engines** action reuses it when the source revision
matches, ensuring that the comparison sees the same token identities shown in
the workbench. Formatter, compiler, and LSP adapters also accept an injected
front end so a compiled or hot-reloaded language kit can be used consistently.

See [Unified experimental front ends](../../PL0-LanguageKit/Docs/UnifiedExperimentalFrontends.md) for
the data flow, invariants, and next cross-repository integration boundary.

## Shared semantics, compiler, and LSP

`PL0LanguageSession.analyze(_:)` produces one `PL0Analysis` for an exact editor
revision. Its public semantic model contains stable declaration identities,
lexical scopes, resolved references, storage slots, constant values, semantic
classifications, and source-located diagnostics. Compilation and LSP features
consume this same evidence.

The bytecode lowerer therefore no longer performs a separate symbol-resolution
pass. LSP documents retain their own incremental language session, and a ranged
change preserves unchanged token and symbol identities. See
[Semantics, Compiler, and LSP](../../PL0-LanguageKit/Docs/SemanticsCompilerLSP.md) for the model,
Compiler package boundary, and transport roadmap.

## Fine-grained incrementality

The reference LL parser now reuses both clean and recovered token-delimited
regions. Recovered reuse replays the cached diagnostics, expected tokens, and
repair actions at their current UTF-16 positions. Semantic analysis separately
reuses stable declaration signatures and reference bindings, invalidating a
binding only when the declaration chain capable of resolving that spelling
changes. Reuse and invalidation counts appear in the Semantics view and in
experiment bundles as the independent `semanticNodes` dimension.

Every incremental semantic result and compiled program in the edit campaign is
checked against a fresh full analysis and lowering. The exact cache invariants,
tests, and intentionally unclaimed LR/Earley/Compiler reuse are described in
[Fine-grained incrementality](../../PL0-LanguageKit/Docs/FineGrainedIncrementality.md).

## Adding a format

1. Create a type conforming to `DocumentFormat` (see `MarkdownFormat.swift`):

   ```swift
   struct TOMLFormat: DocumentFormat {
       let id = "toml"
       let displayName = "TOML"
       let contentTypes: [UTType] = [UTType(importedAs: "org.toml")]
       let fileExtensions = ["toml"]

       // Lowest priority first: later rules win where they overlap.
       var highlightRules: [HighlightRule] {
           [
               HighlightRule(#"^\s*\[[^\]\n]+\]"#, .heading),
               HighlightRule(#""[^"\n]*""#, .string),
               HighlightRule(#"#.*$"#, .comment),      // opaque rules last
           ]
       }
       func makePreviewRenderer() -> (any PreviewRenderer)? { nil }
   }
   ```
2. Add it to the `FormatRegistry` passed to `EditorDocument`/`ModEditDocument`.
   The app's default is `FormatRegistry.standard`; tests often build their own.
3. If the syntax has constructs that span lines, implement `StatefulScanner`
   and return an instance from `var scanner` (see `MarkdownScanner` and
   `HTMLScanner`). The default is `nil`, which uses only the regex rules.
4. Declare the type in `Info.plist` (`UTImportedTypeDeclarations` and
   `CFBundleDocumentTypes`) if the system does not know it. AppKit asks for
   document types on the class before a document exists, so also add the format
   to `FormatRegistry.standard` for Finder registration.
5. Add tests: `FormatTests.swift` already checks that **every** shipped rule
   compiles, so a typo cannot silently disable highlighting.

Explicit format choices are persisted per file URL by
`FormatPreferenceStore`; saved IDs are validated against the document's
registry before use.

A new preview is a `PreviewRenderer` returning an HTML string; wrap bodies with
`PreviewPage.wrap(body:)` and escape text with `HTMLEscaping.escape`.

## Project layout

```
Package.swift
Version.json                        single version source (marketing, build, channel)
Docs/Versioning.md                  version, tag and release policy
Release/EcosystemVersions.json      current ecosystem tag snapshot
scripts/make-app.sh                 build ModEdit.app
scripts/package-release.sh          build and zip the release app
scripts/version.sh                  sync/check/bump version metadata
scripts/verify-ecosystem-versions.sh  validate tags and dependency pins
scripts/verify-clean-checkout.sh    pre-release build in a temporary copy
scripts/benchmark-large-files.sh    run the 10/50 MB benchmark
Sources/
  ModEditApp/                       @main entry point, Info.plist
  ModEditCore/
    ModEditApplication.swift        AppKit application, delegate and main menu
    Version.swift                   generated version constants (do not edit)
    Model/ModEditDocument.swift     NSDocument shell and window controller
    Formats/                        DocumentFormat, FormatRegistry, PreferenceStore, formats
    Highlighting/                   Token, Tokenizer, scanners, DirtyRange, EditorTheme, StorageHighlighter
    IO/TextIO.swift
    Export/                         preview HTML/PDF export, resource embedding, page options
    Model/                          EditorDocument, EditorModel, LineIndex, LineNumberSource
    Preview/                        PreviewRenderer, RenderedHTML, MarkdownHTML, MarkdownMath,
                                    escaping, page, limits, web-view security config,
                                    kit-owned DOT/LaTeX conversion is hosted by AppKit
    Workbench/                      PL/0 parser inspector
    UI/                             root/status bar, editor/gutter, preview
  RenderedText/                     compatibility exports for MarkdownLanguage and RenderedTextCore
Tests/ModEditTests/                 Swift Testing suites
../Markdown-LanguageKit/            Markdown implementation, projection model and conformance tests
../PL0-LanguageKit/                 language, grammar, conformance corpus and tests
.github/workflows/ci.yml            truth, debug + release build, tests and packaged artifact
```

## Design decisions

* **Semantic tokens, not AppKit attributes, in formats.** Formats say *what* text
  is (`TokenKind`); `EditorTheme` says how it looks. Formats become pure,
  `Sendable` and testable; theming is one file.
* **One adaptive theme, explicit light and dark palettes.** `EditorTheme` builds
  dynamic `NSColor`s from both palettes, so AppKit resolves the right colours
  when it draws and an appearance switch needs no re-highlighting. The editor
  background, current-line fill, gutter, caret and every token kind come from
  the same theme.
* **Settings are one versioned JSON value, applied live.** `EditorPreferences`
  publishes one normalized `EditorSettings` value and persists it as a single
  `UserDefaults` blob. Appearance is applied to `NSApp`; font family and size
  update the live text view and rendered styler, then re-highlight through the
  normal chunked or rendered path. Soft wrap changes only the text container
  and scroller, so it never touches text, selection or undo. A corrupt or
  missing blob fails closed to the defaults instead of half-applying old keys.
* **Soft wrapping is a layout concern, not a document concern.** Line numbers
  come from the shared logical `LineIndex`, so a wrapped line is numbered once.
  Current-line drawing asks TextKit for every visual fragment of the caret's
  logical line instead of assuming one fragment per line.
* **Encoding and BOM are part of the document snapshot.** Saving replays the
  exact UTF-16 byte order and BOM state that was read. UTF-16 is decoded before
  UTF-8 when its zero-byte pattern is unambiguous, because ASCII UTF-16 is also
  valid UTF-8 containing NULs.
* **Immutable registry, injected where it is used.** No registration step to
  forget or race. `EditorDocument`, `EditorModel`, `ModEditDocument` and the
  status-bar picker take a `FormatRegistry`, so tests can supply a small one
  instead of depending on `.standard`.
* **Formats carry an optional scanner, not a mode enum.** A `StatefulScanner`
  owns its own state type and is layered around the regex rules. Adding a
  syntax with multiline constructs means implementing the protocol (and
  choosing which tokens go before or after the regex pass), not adding another
  branch to the tokenizer.
* **Explicit format choices survive reopening.** `FormatPreferenceStore`
  records the chosen format ID against the standardized file URL, and the
  saved ID is validated against the document's registry. This is separate from
  the file's type: a `.txt` note can stay Markdown across launches.
* **Document shell vs. buffer split.** `NSDocument` owns windows, save panels,
  undo change counts and the disk write. The persisted text stays in a
  lock-protected buffer that hands out immutable snapshots, while UI state lives
  in a `@MainActor` model. This keeps saving off the main thread without racing
  ongoing typing.
* **Success means the write finished.** SwiftUI's `ReferenceFileDocument` exposes
  no post-write callback, so save success is recorded only in `NSDocument`'s
  save completion handler. A failed or interrupted write leaves the document
  dirty, and an older completed save cannot mark newer edits clean.
* **Rules are ordered by priority** ("later wins") so comments and code spans
  reliably override anything matching inside them.
* **State machines for multiline syntax live behind a protocol.** Markdown
  fences and HTML tags/comments implement `StatefulScanner`; regex rules remain
  useful for local tokens. Tokens are clipped to the dirty lines before AppKit
  attributes change.
* **No whole-document copies on hot paths.** A local highlight pass reads
  `NSTextStorage.mutableString`, copies only the dirty-line substring for the
  regex rules and scans for fence/tag candidates with a chunked `memchr` window.
  The line index is updated in place. Full snapshots exist only for saving and
  small previews; the preview refuses documents above 5 MB.
* **One incremental state machine per pass.** A full-document highlight splits on
  line boundaries and carries one `Tokenizer.State` between chunks, so Markdown
  fences and HTML tags/comments are scanned once instead of re-reading the
  prefix per chunk. Each chunk boundary also caches a line-aligned checkpoint;
  a later dirty-line pass resumes from the nearest checkpoint at or before the
  edit. Checkpoints at and after a character edit are discarded. If an edit
  lands mid-pass, the pass restarts because the carried offsets are stale; the
  edit itself is coloured immediately by the debounced local pass.
* **Preview rendering is off the main actor.** The preview snapshots the source
  on the main actor, renders Markdown/LaTeX/HTML on a detached task, then
  returns to the main actor for the `WKWebView` load and scroll restoration.
  Cancellation is forwarded to the detached render, and identical HTML is
  skipped before the web view is touched. The document directory travels with
  the render request and is also the load's base URL, so local resources resolve
  without being inlined into the HTML.
* **Export renders the preview, not an approximation of it.** Both export
  commands reuse the pane's `PreviewRenderer` and document directory, so
  Markdown, LaTeX, HTML and DOT output matches what was on screen. PDF uses an
  offscreen `WKWebView` with the same no-JavaScript, non-persistent
  configuration and navigation policy; user HTML keeps the injected CSP. The
  exporter measures rendered text lines and replaced elements, moves page
  breaks into safe gaps, and composes fixed-size paper pages with the selected
  margins. HTML export embeds local resources as `data:` URLs so the file is
  portable; remote resources stay blocked. Export refuses documents above the
  5 MB preview cap, keeps DOT's 65,536-unit preview limit, and rejects empty
  PDF data before replacing a file.
* **One shared incremental line index.** The document owns the UTF-16 line
  starts. A text edit rebuilds only the affected line window and shifts the
  remaining starts; the status bar and gutter both read that index instead of
  maintaining their own copies.
* **Generation-based view synchronization.** Editor-originated mutations record
  the document generation immediately. A different generation is treated as an
  external replacement and pulled into the text view, covering reload/revert.
* **Generation-based save status.** Save snapshots carry their source generation.
  A completed older autosave cannot incorrectly mark a newer edit clean.
* **Small public surface.** Only `ModEditApplication` and the generated
  `ModEditVersion` constants are public.
* **Language engine outside the editor.** `PL0Language` exposes immutable,
  `Sendable` snapshots and results. ModEdit is one client; command-line and LSP
  executables can consume the same engine later.
* **Recovery is data.** Insertions and deletions are explicit result values,
  making recovery observable, testable and suitable for editor code actions.
* **Parser visualization is ephemeral.** Diagnostics and recovery markers use
  temporary layout attributes and a revision-bound presentation model. They do
  not enter text storage, undo registration or persistence.

## Known limitations

* **Partial language grammars.** The stateful scanner handles multiline Markdown
  fences and HTML tags/comments, but it is not a complete CommonMark or HTML
  parser. Grammar-backed providers and embedded-language region discovery run
  separately from source coloring; their coverage is described in the capability matrix.
* **Rendered editing is hybrid.** The caret line always shows literal source, so
  markup is visible wherever you are editing. Display-only content uses glyph
  substitution. Standalone local files and `data:` images are drawn as
  attachments; inline images, remote URLs, unresolved paths and documents
  without a file location keep their alt text. Display strings that are longer
  than their source range or contain control characters fall back to source
  spelling. Missing glyphs are resolved through Core Text fallback fonts; a
  character with no fallback (or only `LastResort`) also keeps its source
  spelling. Collapsed characters remain in storage with zero width, so text
  selection may visually begin or end on hidden syntax, and the substitution
  slots map to source characters rather than a separate rendered-text buffer.
* **Scroll synchronisation is block-granular and Markdown-only.** The preview
  follows the caret's source line and reports the block at its viewport top;
  scrolling it reveals that line in the editor without moving the caret.
  Anchors exist for headings, paragraphs, lists and list items, block quotes,
  tables, thematic breaks and fenced code, so inline links or very short blocks
  can map to a neighbouring line. The preview does not mirror the selection,
  find results or rendered-mode caret positions, and LaTeX and HTML previews
  keep their independent scroll position.
* **Markdown preview is still a subset.** Rendered editing and the preview
  share the `RenderedText` projection, including setext headings, nested and
  task lists, tables, strikethrough and block-quote lists. Images resolve from
  `data:image` payloads or local destinations in documents with a file location;
  remote images and images in untitled documents keep their alt text. Table
  column alignment and embedded-language highlighting remain roadmap work.
  Markdown and LaTeX previews use LaTeX-LanguageKit’s `LaTeXRendering` product
  and its bundled KaTeX 0.19.1 to produce static MathML.
  Fractions, radicals, and scripts work offline in WebKit and HTML/PDF exports.
  Incomplete expressions use delimiter recovery or display their source.
* **Preview resources are local-only.** The base URL is the document directory,
  so relative and absolute local resources load, but remote stylesheets, images,
  fonts and media stay blocked by policy. Documents without a file location
  cannot resolve relative resources.
* **Preview export is HTML/PDF.** Plain text, PL/0, JSON and CSS have no
  renderer, so they cannot be exported. PDF pagination measures text lines and
  replaced elements in WebKit; a single element taller than a page (or a very
  large table) is split at the page interval. HTML export embeds local images,
  fonts, media and stylesheets up to a per-resource and total budget; remote
  resources stay blocked, and an over-budget or missing local resource keeps
  its original reference. DOT export keeps the native preview's 65,536-unit,
  200-node and 400-edge limits.
* **Editor typography is limited and local to the editor.** Settings offer
  three monospaced families and 10–24 pt. Family and size affect source and
  rendered-editing text, not the preview stylesheet or its code blocks.
  Appearance is app-wide (System, Light or Dark), not per window, and a font
  family that is not installed falls back to the system monospaced font.
* **Rendering has source-length limits.** Preview accepts up to 5 × 1,024²
  UTF-16 units; LaTeX rendered editing accepts 512 × 1,024 UTF-16 units. These
  are not encoded file-byte limits. Markdown rendered editing has no matching
  512K gate. Larger documents remain editable and savable in source mode; the
  preview pane shows a notice instead of copying and rendering them.
* **TextKit and parser boundaries still scale with document size.** The document
  model now uses a balanced UTF-16 rope with subtree line counts. Small edits no
  longer shift its entire suffix or a flat line-offset array. TextKit still owns
  separate mutable storage, and the first whole-text snapshot after an edit is
  O(n); later readers share that immutable snapshot. See the
  [storage measurements](DocumentStorageScaling.md) for scope and tradeoffs.
* **Checkpoint recovery is bounded, not zero.** A local highlight pass resumes
  from the nearest scanner checkpoint, normally the previous full-pass chunk
  (about 32–50k UTF-16 units). An edit near the top of the document invalidates
  every later checkpoint, so a later edit far from it replays the prefix once
  (about 115 ms on a 50 MB Markdown file). Subsequent passes reuse the new
  checkpoint. The initial full pass over that file takes about 18 s, in
  cancellable chunks that yield so editing stays responsive.
* **BOM-less UTF-16 detection is conservative.** Files without a BOM are
  recognised when their zero-byte pattern is unambiguous (typically ASCII or
  Latin text). Other UTF-16 files should carry a BOM; otherwise they may be
  interpreted as a legacy single-byte encoding.
* **Status columns use UTF-16 offsets.** This matches AppKit and LSP position
  accounting, but a grapheme such as a composed emoji can occupy several columns.
* **Desktop and iPad have different scope.** The macOS client uses ModEditAppKit.
  ModEditCore supports macOS/iOS without UI-framework imports; the native iPadOS
  17 client provides Markdown and DOT workflows, not desktop feature parity.
  See [the core split](CoreSplit.md) and [iPad setup](../iPad/README.md).
* **Parser reuse is conservative and region-based.** The reference LL parser
  memoizes clean and recovered grammar regions, including recovery evidence.
  Invalidated ancestor paths and the program root are rebuilt; individual
  production repair is not attempted.
* **The PL/0 grammatical CST is normalized.** Its terminal view contains
  significant source, missing and skipped tokens. The lexer now separately
  retains a lossless, identity-preserving stream of whitespace, comments and
  significant tokens, but trivia is not yet attached to individual CST nodes.
* **The PL/0 VM is deliberately small.** Values are checked machine integers;
  the controlled grammar has no input/output statement, so execution results
  currently expose final global variables rather than a console stream.
* **LSP providers and transport have separate owners.** Language kits own
  diagnostics, recovery text and binding-safe queries. LanguageToolingLSP owns
  framing, stdio and generic wire endpoints. The optional PL/0 server exposes
  definitions, references, rename, quick fixes, completion, hover and full semantic
  tokens. Cancellation reaches queued/active requests through the shared ordered
  scheduler; synchronous parser work is not forcibly interrupted.
* **Recovery remains normalized.** LR-Parsing supplies the reduction tree and
  Earley-Parser supplies the packed forest. For the existing editor recovery
  view, rejected input still falls back to the compatibility recovery parser.
  Removing that final handwritten parser requires projecting LL-Parsing's
  recovery tree and edits into the editor CST without losing source fidelity.
* **Grammar Workbench is opt-in and out-of-process.** ModEdit does not build,
  locate or launch an unspecified Workbench binary automatically. Both paths
  must be supplied through environment variables. The bundled external grammar
  currently skips whitespace and `//` comments; ModEdit's native lexer also
  supports block comments.
* **Ecosystem comparison is recognition-oriented.** All ten packages run
  directly, but the comparison rows currently show portable acceptance,
  derivation, forest and replay summaries rather than every engine-specific
  internal structure. CYK currently prints normalization warnings for nullable
  PL/0 productions; those messages originate in CYK-Parser.

## Contributing

* Keep formats free of AppKit types; put visual choices in `EditorTheme`.
* Every behaviour change needs a test (`swift test` must pass).
* Escape anything inserted into HTML (`HTMLEscaping.escape`).
* Document non-obvious decisions with `///` comments, especially invariants.

## License

See [LICENSE](../LICENSE).

## Bibliographies and citations

Open `.bib` files as **BibTeX** source. Entry/field coloring comes from the
language kit; the Problems pane offers linked syntax repairs, including a
single insertion for multiple missing closing delimiters at end of file.
Repairs use the normal version-checked source-edit path and support Undo.
BibTeX has no rendered preview.

In a saved LaTeX root, declare `\bibliography{refs}` or
`\addbibresource[options]{refs.bib}`. Paths are relative to the TeX file that
declares them, including declarations inside `\input`/`\include` files.
Go to Definition on a citation key opens its bibliography entry; invoking it
on a resource argument opens the bibliography file. Each key in
`\cite[see][p. 3]{first, second}` is navigable separately. The Problems pane
reports unreadable bibliographies and missing or ambiguous citation keys.

Open, unsaved bibliography buffers override their disk versions. Saved LaTeX
windows recheck external project sources periodically. As with label navigation,
project resolution currently follows the active saved document as its root;
opening an included chapter independently does not discover its parent root.

This is source analysis, not a BibTeX/Biber processor: it does not execute macros,
load remote resources, apply bibliography styles or render a formatted reference
list. Unchanged bibliography files reuse their analysis; edited bibliography
files currently receive a complete grammar/lexical pass.

### Markdown table suggestions

In Markdown mode, the Problems pane offers informational actions for table rows
with fewer explicit cells than the header. Short rows are valid Markdown; the
suggestion simply makes their empty cells explicit. For a three-column table,
`| value |` can become `| value |  |  |` in one undoable edit.

The inline hint shows the exact insertion without adding characters until you
accept it. Existing cell contents, escaped pipes, trailing whitespace and line
endings are preserved. Edits invalidate old actions; undo restores the previous
row and its current suggestion. Filling the cells manually clears the hint.

This first increment covers recognized top-level tables. Prose, code fences,
indented code and container-nested tables do not receive speculative fixes.
Extra cells are not removed and missing separator rows are not guessed.

### Markdown reference navigation

Place the caret in `[caption][key]`, `[key][]`, a resolved shortcut `[key]`, or a
reference image and choose **Go to Definition** to select the definition label in
the same document. Forward references work. Problems reports unresolved complete
explicit references and informational duplicate-definition notices. CommonMark's
first definition remains the navigation target when duplicates exist.

Renaming, adding or deleting a definition refreshes the bindings, including
references earlier in the document. Navigation uses the current revision and
selection; it does not apply stale ranges after typing. Code examples, comments,
inline link destinations and ordinary unresolved `[bracketed prose]` do not
produce unresolved-reference warnings.

This initial workflow covers simple single-line reference forms and definitions.
It does not yet include cross-document references, escaped/entity labels, nested
bracket captions, multiline definitions or footnotes. Reference completion and
binding-checked rename are available through the shared provider/LSP workflow.

### Reusing language services through LSP

Markdown reference navigation, binding diagnostics and table suggestions now come
from `MarkdownProvider` in Markdown-LanguageKit. ModEdit adds its source
highlighting and revision-checked UI; the standalone `markdown-language-server`
uses the same provider over stdio. Its definitions, diagnostic ranges and table
edits therefore share the editor's language policy.

Build and client setup are documented in Markdown-LanguageKit/Docs/LanguageServer.md.
The server exposes Markdown host services plus its composed YAML metadata
diagnostics/repairs. ModEdit's wider embedded-language composition and rendered
editing remain editor capabilities. LaTeX's project server continues
to handle include/label/citation navigation with the shared framing/stdio driver.


The optional `pl0-language-server` now exposes the PL/0 provider over the same
stdio transport. The Markdown and PL/0 servers support Find References and
binding-checked Rename; the LaTeX server supports project-wide label/citation
references and rename plus recovery code actions. These are language-kit/LSP
services. ModEdit now also obtains LaTeX recovery diagnostics and PL/0 insertion
spellings from the kits, keeping native Problems fixes aligned with the servers.
See each kit's `Docs/LanguageServer.md` for setup and supported syntax boundaries.

The three servers also expose completion, plaintext hover and full semantic-token
results. PL/0 uses visible symbols and grammar keywords; Markdown uses validated
reference labels and destinations; LaTeX uses CST control words and project label/
citation keys. The shared transport keeps edits ordered while accepting request
cancellation independently. Cancellation is cooperative; it does not forcibly
interrupt synchronous parser work. Completion resolution/snippets, semantic-token
range/delta and broader workspace discovery remain outside this increment.

### Dependency-aware LaTeX projects

The retained LaTeX project session indexes literal declarations and uses, and
tracks include/bibliography edges, including missing dependencies. Changed
files replace their own facts and index records. Binding changes invalidate
users of those keys; a prose or bibliography-title edit with stable declarations
leaves unrelated binding checks cached. Navigation, diagnostics and language
server queries share the committed index. Failed/cancelled updates preserve the
last successful snapshot and cannot lose pending server invalidations.

ModEdit's macOS host now supplies a complete file-change feed for selective disk
updates. Filesystem events and open-buffer changes refresh Problems automatically;
unchanged closed dependencies retain their loaded sources. Missing-file creation,
atomic saves, directory replacement and symlink retargeting remain visible.
Watcher gaps, coverage changes and application reactivation force conservative
reads. Lightweight metadata checks bridge delayed event delivery without reading
unchanged contents. See [the native feed and its fallback rules](LaTeXProjectUpdates.md).

The standalone server also offers an explicit complete-feed mode to skip unrelated
roots and disk reads. This adds no editor debug pane or cache settings. See
[the project update contract and 62-file work campaign](https://github.com/hakkabon/LaTeX-LanguageKit/blob/main/Docs/ProjectUpdates.md).
