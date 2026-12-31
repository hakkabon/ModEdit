# Native iPad editor

The iPadOS 17 client supports **Markdown, DOT and Pascal**. In the native document
browser, choose Create Document and then **Markdown document**, **DOT graph** or
**Pascal source**. Open existing `.md`, `.markdown`, `.mdown`, `.dot`, `.gv`,
`.pas` and `.p` files from Files.
Unknown text extensions retain the original DOT fallback. TextIO detects the
encoding and byte-order mark; saves preserve them. New documents use UTF-8.

## Markdown authoring

Type in the UIKit source editor, see diagnostics in **Problems**, and apply a
language-owned repair. The rendered preview follows accepted source revisions.
Leading YAML metadata remains editable and colored in source and is omitted
from preview. Markdown table, metadata-delimiter and header-closing repairs use
the same published provider as the desktop language services. Click a diagnostic
to select its source range. **Undo** and **Redo** include applied repairs.

For example, enter:

```markdown
---
title: Hidden metadata
tags: [one
---

# iPad authoring

Body with **strong** text.
```

Problems offers **Insert “]”**. Apply it, undo and redo it, then choose
**Documents** to save and close. Reopen the `.md` file: the repaired source,
heading preview and metadata remain intact. See [architecture and scope](../Docs/iPadMarkdown.md).

## DOT authoring

The existing graph preview, linked source ranges, diagnostics and delimiter
repairs remain available. Export writes a self-contained HTML graph or Letter-size
vector PDF. Export is enabled only when its graph matches the source generation.
During an invalid edit, the previous graph can remain visible, but its source
links and export are disabled. DOT retains the desktop graph/source limits.

## Pascal source editing

The source editor uses the desktop Pascal provider for highlighting and live
diagnostics. Tap a diagnostic in **Problems** to select its source range, or
apply a repair from the same pane. Repairs participate in native undo and redo.
Place the caret on a Pascal reference and tap **Go to Definition** to select
and reveal its declaration in the current file. **Find References** lists uses
in the same file with line and column numbers. Tap a result to reveal it. Pascal uses the full editor
width and saves through the same document browser
as Markdown and DOT.

Use **Rename Symbol** on a Pascal name in a file that parses without errors.
The provider checks the new identifier and validates the resulting bindings
before the editor applies the declaration and usage changes as one undoable
edit.

Typing a dot after a resolved Pascal record receiver opens its member suggestions.
Keep typing in the editor to filter fields by their prefix. Press **Backspace**
to broaden the list, including after **No matching members**. Filtering keeps
the highlighted field if it still matches, or highlights the first match. Deleting the dot
or moving the caret out of the member prefix closes the list. Use **↑** or **↓**
to move the highlight, then press **Tab**, **Return**, or **⌘⌥K** to accept it.
Type a dot to accept the highlighted field and open suggestions for its members.
This also works through array indexes and pointer dereferences, including
`items[i]^.` and `node^.Children[i].`. Multidimensional arrays support both
`grid[i,j].` and `grid[i][j].`. For arrays of pointers, use `grid[i,j]^.` or
`grid[i][j]^.`. These forms also work through record fields, such as
`node^.Children[i,j]^.` and `node^.Children[i][j]^.`. Suggestions stay available
with one missing index operand, such as `node^.Children[i,j+]^.`. The incomplete
expression stays in the source. The same recovery keeps suggestions available
with a missing closing bracket before a dereference, as in
`node^.Children[i,j^.` and `node^.Children[i][j^.`. Completion also works when
both the final operand and the bracket are missing, as in
`node^.Children[i,j+^.` and `node^.Children[i][j+^.`. The missing operand can
also be in an earlier index, as in `node^.Children[i+,j^.` or
`node^.Children[i+][j^.`. Completion also handles one missing operand in
each index and a missing final bracket, as in `node^.Children[i+,j+^.` and
`node^.Children[i+][j+^.`.
Undo (**⌘Z**) and Redo (**⇧⌘Z**) treat each accepted field and its trailing dot
as one edit and restore suggestions for the receiver and prefix at the caret.
A remembered field stays highlighted if it still matches. Otherwise the first
match is highlighted. **Page Up** and **Page Down** move the highlight by one
visible page and stop at the ends of the list. **Home** and **End** jump to the
first and last suggestions. The list scrolls to keep the highlighted field visible.
Tap **Complete** to see suggestions for the current Pascal caret position.
For example, after typing `item.Va` for a record with a `Value` field, tap
**Value** to replace the partial name. With a hardware keyboard, press **⌘⌥K**
to open completion and **↑** or **↓** to move the highlight. Press **Tab**, **Return**,
or **⌘⌥K** to accept the highlighted suggestion. **Esc** closes the list and
returns focus to the source editor. Completion edits support Undo and Redo.

Tap **Symbol Information** with the caret on a Pascal name to see the
provider's description of that symbol.

Open **Document Outline** to see Pascal declarations in source order with
their kind and location. Tap a declaration to select and reveal it.

With the caret in a complete multiline Pascal construct, tap **Fold Syntax**
to hide its interior lines. **Unfold All** restores them. Folding changes the
display only, and edits clear the folds.

**Expand Selection** grows the current Pascal selection to the next enclosing
parser range. Tap again to select a larger construct.

When you scroll past a Pascal routine's declaration, its heading stays visible
at the top of the source editor while you are inside that routine.

**Syntax Tree** shows the read-only Pascal CST beside the source at regular
widths and below it in narrow windows. The inspector highlights the node at
the caret while the source editor keeps focus. The adjacent **Token Stream**
shows the provider’s tokens and highlights those covered by the selection.
Tap a node or token to reveal its original source range. Recovery entries show
missing tokens at their insertion points and skipped tokens at their original
ranges. Tapping an entry navigates to that range. Missing tokens also appear
as dimmed inline hints in the source editor. Tap a hint to apply its provider
repair, or use **Problems**. Undo restores the original source and its hint.

Pascal diagnostics are underlined at their reported source ranges. Tap an
underline to open **Problems** and select its diagnostic. Tap a Problems
row to reveal the same source range. Pascal Problems rows include severity,
file and position, and a source excerpt. An underline marks a reported
range and a caret marks a missing token’s insertion point. Each Pascal quick
fix appears beneath the diagnostic it addresses. **Previous Problem** and
**Next Problem** move through the displayed list, wrapping at its ends and
revealing the selected problem in the source. With a hardware keyboard and
the source editor focused, press **⌘⌥↑** for Previous Problem or **⌘⌥↓** for
Next Problem. The shortcut opens Problems if it is closed. Press **⌘⌥→** to
apply the first quick fix shown under the selected problem.

## Shared services and native responsibilities

`ModEditCore` supplies the atomic UTF-16 rope, encoding/BOM round trip, coalesced
source transitions, incremental Markdown authoring session, safe HTML/math
rendering, and DOT geometry/export. The app imports that package product rather
than compiling copies of core source files.

The native `UIDocumentBrowserViewController` offers the explicit creation choice.
`UIDocument` owns file coordination and saving. Its background writes use the
core's atomic text/encoding snapshot. A document stays open if closing/saving
fails. Scoped file access lasts until the document closes. The source view
protects marked-text composition; revision-bound repairs use UITextView's native
undo manager. Source and preview sit side by side at regular widths and stack
in narrow windows. Preview and Problems can each be hidden.

## Build and test

Xcode 16.3 or newer and iPadOS 17 or newer are required. The local ModEdit package
resolves published GitHub dependencies, including Pascal-LanguageKit 0.10.40
with rename support for iPadOS.

```sh
scripts/build-ipad.sh
xcrun simctl list devices available
scripts/build-ipad.sh 'platform=iOS Simulator,id=YOUR-IPAD-SIMULATOR-ID' test
```

The UI suite exercises DOT creation/repair/save/reopen and Markdown creation,
metadata diagnostics, preview, repair, undo/redo, save and reopen. The Pascal
test covers live errors, a provider repair, undo/redo and saving and reopening
a `.pas` file. Core tests also
cover Unicode/CRLF ranges, canonically equivalent source spellings, incremental
versus fresh preview, unchanged revisions, and atomic rejection of stale edits.

The Xcode project is `iPad/ModEdit-iPad.xcodeproj`. Simulator output is
`iPad/DerivedData/Build/Products/Debug-iphonesimulator/ModEdit-iPad.app`.
Set `MODEDIT_DERIVED_DATA` to select another build directory.

For a paired device, configure your Apple development team and enable Developer
Mode, then run:

```sh
MODEDIT_SIGNING_TEAM=YOUR_TEAM_ID scripts/build-ipad.sh \
    'platform=iOS,id=YOUR_IPAD_DEVICE_ID' test
```

Use `build` instead of `test` to build without running the suite. Xcode Run installs and launches on a paired device.
Physical-device and input-method checks should complement Simulator automation.

In Xcode, run `PadPascalCompletionTests` for the Pascal completion regression
suite. Every chained receiver case checks completion, Undo, Redo, and highlight
restoration.

## Current verification

The Markdown/DOT UI suite passed on the iPad Pro 11-inch (4th generation),
iPadOS 17.0 Simulator. Markdown repair undo/redo also passed after rotation.
The shared/macOS regression suite passed 408 tests. CI runs the native workflows
on an available iPadOS 17-or-newer Simulator; device testing remains separate.
