# Markdown authoring on iPad

The native client now offers a complete Markdown source-editing loop alongside
DOT: create/open, type, diagnose, repair, preview, save, and reopen.

## Ownership

- Markdown-LanguageKit 0.2.0 and its YAML 0.1.1 provider own language diagnostics,
  accepted repair spellings, metadata regions and incremental Markdown parsing.
- `MarkdownAuthoringSession` in ModEditCore retains a LanguageToolingDocument and
  MarkdownRenderedText projection. It uses exact coalesced UTF-16 transitions,
  preserves reusable blocks, and renders their shared semantic runs as safe HTML.
- UIKit owns input, selection and undo. SwiftUI presents the panes; a
  nonpersistent, JavaScript-disabled WKWebView displays the generated preview.
- UIDocument and the native document browser own file coordination, creation and
  saving. The shared EditorTextDocument supplies the synchronized rope and atomic
  encoding/BOM/source snapshot; no background save reads a SwiftUI binding.

## Correctness boundaries

The document browser asks which format to create. A filename determines how an
opened text file is analyzed; importing a document does not silently convert it
or strip its metadata. Native close completes saving before dismissing the editor.

Analysis, colors, source links, export and repair buttons are tied to source
generations. A String task ID is insufficient: composed/decomposed Unicode can
compare equal while having different UTF-16 ranges. Queued native edits also
carry the generation of their base snapshot; an external reload rejects an old
range rather than applying it to shorter/newer storage.

Repairs must belong to the current analysis and have a language-approved literal
replacement. They enter UITextView's normal edit path and undo manager. Neither
repairs nor highlighting replace marked text during active composition. Closing
explicitly ends editing before saving.

The provider and projection remain retained across edits. Cancellation prevents
stale publication rather than pretending it can interrupt a synchronous parser.
If the provider is still updating, a newer task waits briefly and retries against
its accepted snapshot. The projection can reconstruct from current source if it
cannot apply a retained transition safely.

## Present scope

This is source editing plus rendered preview, not the desktop's hybrid glyph
projection. The preview uses the shared prose/math renderer and omits YAML
metadata. HTML is escaped, link navigation is blocked, and no page JavaScript
runs. Relative/remote images remain alt text in this first iPad Markdown view.
Preview has the shared UTF-16 source-length cap; source remains editable.

The default Markdown/YAML provider is adopted here. Desktop-only composition
with other fenced language providers, semantic navigation UI, Markdown export,
folding, and the other desktop document formats remain later adoption work.
DOT retains its existing HTML/PDF export.

## Validation

Run `swift test --jobs 2` for the Mac/shared-core regressions and the destination-
specific command in the [iPad guide](../iPad/README.md) for native interaction.
The Simulator cases check real text input, repaired source, undo/redo, preview,
file creation, closing and reopening. They do not establish physical-keyboard,
VoiceOver, or multilingual input-method coverage on a real device.

### Verified increment

The shared/macOS suite passed **408 tests**, including six authoring/store tests.
The completed client also passed the generic Simulator build.
Both native UI workflows passed on the iPad Pro 11-inch (4th generation), iPadOS
17.0 Simulator with Xcode 16.4: DOT create/repair/save/reopen, and Markdown
metadata diagnosis, preview, repair, rotation, undo/redo and save/reopen. The
public dependencies remain unchanged; no language-kit publication is required.
CI now selects an available iPadOS 17-or-newer Simulator and runs both workflows
in addition to the generic build and lockfile check.
