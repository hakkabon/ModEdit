# AsciiDoc authoring profile

AsciiDoc is an external language provider for `.adoc`, `.asciidoc` and `.asc` documents. The initial presentation is source editing with provider-owned highlighting, a rendered preview, and linked Problems fixes/inline recovery ghosts. Hybrid rendered editing is deferred.

The kit owns executable block and inline grammars. Grammar reads the BNF/lexical definitions; Lexer performs restart/convergence; LL-Parsing builds trees, reuses accepted rules and recovers missing delimiters. ModEdit contains only the provider, document-type and preview adapters. Preview/export uses the same grammar projection as source analysis, with source-line anchors.

The initial profile supports headings, paragraphs, flat lists, document attributes, constrained single-level emphasis/monospace, HTTP(S) links and four-character literal/source-block delimiters. Attributes remain in source but are not expanded. Literal/source contents are opaque to inline formatting. An unclosed block can recover before a following heading; a matched block keeps headings inside it literal.

Includes, raw HTML, executable macros and remote images are not evaluated. Recognized unsupported directives are shown as escaped text with information notices. This is a bounded profile, not an Asciidoctor replacement; tables, nested lists, attribute expansion and richer inline syntax remain future work.

AsciiDoc-LanguageKit is published at `0.1.0`, commit `384b50235fb59448987b2b48ec573d0d2a0df7be`. ModEdit uses the public GitHub dependency; no AsciiDoc package override is required.

Delimiter fixes containing newlines use `↵` in the inline ghost hint. Applying the Problems fix inserts real line endings, and undo restores the previous source. The ghost never inserts display-only symbols into text storage.

## Validation and release handoff

The 0.1.0 candidate passed nine kit tests (including a 100-edit incremental/fresh differential campaign) and the full 390-test editor suite. Four focused opening, preview, ghost and real-window recovery checks also passed after resolving the published package. The public pin resolves to commit `384b50235fb59448987b2b48ec573d0d2a0df7be`.

The ecosystem audit still reports the pre-existing Markdown-LanguageKit and Language-Tooling edit overrides as missing public pins. Those belong to the earlier YAML/front-matter release handoff. AsciiDoc itself has no local package override; ModEdit changes remain local and uncommitted.
