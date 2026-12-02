# Development history and roadmap

The first ecosystem-integration phase is complete in ModEdit: the shared
language experiment schema, deterministic bundle format, PL/0 adapter, fallback
disclosure and reuse/recovery evidence are implemented. Adoption by the sibling
repositories and embedding Parser's portable semantic/operational snapshots are
the next cross-repository steps.

The second phase is also complete locally: `PL0.grammar` is a packaged single
source for lexical declarations and generated-parser productions, results carry
its fingerprinted identity, Workbench drift is visible, and lossless trivia is
available to formatters and future refactorings. Grammar-Macros generation and
adoption by sibling repositories remain cross-repository follow-up work.

The corrected third phase now links and executes the actual package engines.
The duplicated local SLR generator, LR runtime, Earley chart and forest builder
have been deleted. Remaining migration work is deliberately visible: replace
the compatibility recovery parser with LL-Parsing recovery projection, move
the PL/0 scanner onto Lexer while retaining incremental trivia identities, and
adapt PL/0 lowering to Compiler rather than maintaining parallel infrastructure.

The fourth phase is complete inside ModEdit: editor parsing, direct engine
comparison, formatting and compilation share one prepared document input, and
the LSP/standalone consumers use the same configurable front-end abstraction.
Promoting that prepared-session boundary into a shared ecosystem package is the
next cross-repository step for Grammar-REPL and Grammar-Workbench.

The fifth phase is complete locally: semantics has one public, source-located
model shared by the compiler, workbench, and LSP adapter. Compilation lowers
resolved lexical addresses and exports Compiler-compatible syntax artifacts;
LSP analysis is incremental and provides diagnostics, completion, definition,
hover, references, and encoded semantic tokens. The next ecosystem step is to
extend Compiler's IR with explicit static-link operations so nested PL/0
procedures can move onto the shared backend without weakening their semantics.

The sixth phase is complete for the state ModEdit owns: reference-parser
regions—including recovered regions—and semantic declarations/bindings are
genuinely reused with stable-token and dependency proofs. Exact measurements
are exported through the shared experiment contract, and differential edit
campaigns compare semantics and bytecode against fresh runs. Native LR stack,
Earley chart/forest, and Compiler IR reuse remain work in their owning ecosystem
packages; ModEdit deliberately continues to identify their current adapter
evidence as stable-prefix reuse.

1. **Parser comparison laboratory.** Add stepping and forest visualization to
   the connected native traces; project the now-connected Earley-table, CYK and
   RNGLR results into recovery-cost and full-versus-incremental differential
   experiment bundles.
2. **Ecosystem-native incrementality.** Add resumable LR stacks, dependency-
   indexed Earley chart/forest invalidation, and stable Compiler IR blocks to
   their owning packages; consume those APIs here. Add mutation minimization and
   grammar-aware mutation operators to the existing differential campaigns.
3. **Standards-facing LSP transport.** Wrap the implemented, version-safe
   `PL0LSPAdapter` in JSON-RPC framing, add initialize/capability negotiation,
   cancellation and the standard delta-encoded semantic-token wire format.
4. **Rendering inside the editor.** Hybrid rendered editing is implemented:
   `RenderedEditorPresentation` collapses `RenderedText` runs outside the caret
   line, the caret moves through source/display positions, and layout-manager
   glyph substitution draws entities, escapes, list markers, thematic breaks and
   inline-code content. Standalone local and `data:` images are drawn as
   attachments, and missing display glyphs resolve through fallback fonts.
   Remaining work is inline media, attachment-aware selection geometry, and
   sharing incremental Markdown parsing with the preview.
5. **Scroll and caret synchronisation** between source and preview. Markdown
   now emits one-based source-line anchors, the preview follows the caret, and
   user scrolling reveals the matching editor line without moving the caret.
   Remaining work is selection and find-result mirroring, finer-grained anchors,
   and extending synchronisation to other formats once they share a source map.
6. **Real markup parsers:** `swift-markdown` now drives the `RenderedText`
   projection, and rendered editing and the WebKit preview both render from it.
   KaTeX typesets math in previews and exports.
7. **Relative resources in the preview** are implemented: the pane loads with
   the document directory as its base URL, Markdown emits local images only for
   located documents, and Save As refreshes the base URL. Remote resources stay
   blocked by policy.
8. **Editor settings** are implemented: app-wide System/Light/Dark appearance,
   System Monospaced/Menlo/Monaco font families, 10–24 pt sizes, and a persisted
   soft-wrap toggle with a View menu item. Remaining work is extending the same
   controls to the preview and the iPad prototype.
9. **Preview export** is implemented: File > Export as HTML… / PDF… renders the
   same page as the live preview, with the same security policy and size cap.
   Item 10 adds paginated paper sizes and margins, portable HTML resources, and
   export for the custom DOT preview.
10. **Export polish** is implemented: PDFs paginate onto Letter, A4 or Legal
    paper with four margin presets; HTML embeds local resources so it can be
    moved away from the document directory; DOT graphs export through the same
    HTML/PDF pipeline; and the iPad prototype exports its native graph as HTML
    or a Letter-size vector PDF.
