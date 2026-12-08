# Markdown metadata

Leading `---` front matter is an embedded YAML metadata profile. Metadata stays visible and editable in the source; it is omitted from the rendered preview and HTML/PDF export. Body headings retain their original source locations.

Supported forms are top-level fields, quoted and plain scalars, comments, and flow lists/maps (including multiline collections). Indented block collections, block scalars, anchors, aliases and tags receive information notices rather than speculative fixes. This does not add a standalone YAML format or full YAML validation.

The language kit owns its executable Grammar lexical/BNF definition, using Lexer restart/convergence and LL parser reuse/recovery. ModEdit composes that provider alongside existing fenced-code islands. Problems shows linked quote and flow-delimiter repairs. Missing front-matter closing markers are handled by Markdown itself; an unfinished header recovers at the first blank line so following prose remains visible.

Metadata is opaque to Markdown links, tables, math and code-fence discovery. Markdown references and rename continue to operate in the body. Embedded source ranges are UTF-16 offsets into the original document; metadata never becomes a separately copied user document.

Development candidates: YAML-LanguageKit 0.1.0, Language-Tooling 0.10.6 and Markdown-LanguageKit 0.2.0. Public publication and final standalone pins are pending approval. Temporary package edits are used only for integration testing.
