# Markdown metadata

Leading `---` front matter is an embedded YAML metadata profile. Metadata stays visible and editable in the source; it is omitted from the rendered preview and HTML/PDF export. Body headings retain their original source locations.

Supported forms are top-level fields, quoted and plain scalars, comments, and flow lists/maps (including multiline collections). Indented block collections, block scalars, anchors, aliases and tags receive information notices rather than speculative fixes. This does not add a standalone YAML format or full YAML validation.

The language kit owns its executable Grammar lexical/BNF definition, using Lexer restart/convergence and LL parser reuse/recovery. ModEdit composes that provider alongside existing fenced-code islands. Problems shows linked quote and flow-delimiter repairs. Missing front-matter closing markers are handled by Markdown itself; an unfinished header recovers at the first blank line so following prose remains visible.

Metadata is opaque to Markdown links, tables, math and code-fence discovery. Markdown references and rename continue to operate in the body. Embedded source ranges are UTF-16 offsets into the original document; metadata never becomes a separately copied user document.

## Availability

Enabled in ordinary builds through published Markdown-LanguageKit **0.2.0**, Language-Tooling **0.10.6** and YAML-LanguageKit **0.1.1**. No environment flag or SwiftPM edit override is required. ModEdit's manifest and resolved lock require the public APIs that provide the integration.

Markdown 0.2.0 is published at `1fb9f7450d7afddf631377fb8b39ed7e76920a96`; Tooling 0.10.6 is published at `a1b120214628409781d86f327c09b93310e3a269`. YAML 0.1.1 adds signed-app resource lookup; the supported metadata profile is unchanged.

## Editing behavior

The kit's revision-checked YAML tokens color the metadata body through display-only layout attributes. Markdown retains its checkpointed host highlighting. Editing clears the old metadata colors; deleting a header cannot leave YAML styles on the following prose. Marked-text composition is left untouched.

Problems repairs include missing inline YAML delimiters and missing header closers. Multiline fixes display `↵` in their inline ghost, insert actual document line endings when accepted, and support ordinary undo. Metadata stays editable in source while preview and export omit it.

## Validation

The initial metadata integration passed 100 Markdown kit tests, 37 Language-Tooling tests and 401 editor tests, plus the Markdown stdio smoke test. Editor window tests cover metadata coloring, header deletion, linked repairs, undo, stale-action rejection and keeping the body visible after an unfinished header. The generic iPad Simulator build and shared-core boundary check pass with the same published dependencies.

The current public package and archive checks are recorded in [Release consolidation](ReleaseConsolidation.md).
