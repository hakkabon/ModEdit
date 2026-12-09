# Shared editor core and native clients

`ModEditCore` is the portable editing model and preview layer. `ModEditAppKit` owns the macOS document shell, view model, TextKit integration, themes, windows, menus and WebKit/PDF presentation. The macOS executable imports `ModEditAppKit`; the iPad app imports `ModEditCore` through a local Swift package reference.

| Module | Owns |
| --- | --- |
| ModEditCore | Atomic document state with injected format/catalogue policy, UTF-16 rope, line indexing, text encoding/BOM preservation, syntax token/scanner models, source transitions, rendered-text projections, safe HTML/math previews, DOT layout/SVG/vector PDF, pagination data and resource embedding |
| ModEditAppKit | NSDocument, editor scheduling and storage styling, IME handling, AppKit preferences/themes, SwiftUI desktop panes, platform preview adapters and WebKit PDF capture |
| iPad native app | UIDocument/native document browser, UITextView, SwiftUI canvas/panes and Files export; consumes core storage, transitions and graph output |
| Language kits and Language-Tooling | Grammar, lexing, parsing/recovery, reuse evidence and language-service contracts; never depend on an editor UI |

The dependency direction is `ModEditAppKit → ModEditCore → language services`. Core has no AppKit, UIKit, SwiftUI, WebKit or PDFKit imports. It uses portable Apple frameworks such as Core Graphics, Core Text and JavaScriptCore, so “portable” means macOS/iOS, not a Linux renderer promise. Core supports iOS 16; the current native iPad client targets iPadOS 17.

## Shared editing behavior

The lock-protected `EditorTextDocument<Format, Catalog>` owns atomic content, encoding, save generations and observers without depending on UI format types. The desktop supplies its format/catalogue through a small type alias and convenience initializer. The macOS document model and iPad UIDocument use the same immutable-node UTF-16 rope. Both retain their own native text view storage. The iPad document now shares the TextIO encoding/BOM round trip rather than reimplementing UTF-8-only decoding.

`EditorSourceTransition` computes an exact edit between accepted snapshots, including revision hops when UI updates coalesce. It preserves UTF-16 coordinates while respecting the source-edit contract's Character boundaries (including emoji, combining sequences and CRLF). The Mac client retains its direct single-edit fast path and uses this shared calculation when edits coalesce; the iPad client uses it before updating LanguageToolingDocument.

DOT measurement uses Core Text rather than UI-specific fonts. Geometry, SVG and PDF come from one compiled core module. The iPad Xcode project no longer includes core files directly in its source build phase.

## Compatibility and scope

Code that starts the macOS shell must import/link `ModEditAppKit`. Shared model/rendering code imports `ModEditCore`. Tests intentionally import each module they exercise. The AppKit product re-exports the core for its clients; Core never imports the AppKit product.

The iPad UI now supports Markdown authoring alongside DOT. Its shared MarkdownAuthoringSession retains language analysis and incremental preview; the native browser offers an explicit creation choice. The client does not claim desktop feature parity. See [Markdown adoption](iPadMarkdown.md). Signing and physical-device provisioning remain in the existing iPad build workflow.

The front-matter release handoff is complete: Markdown 0.2.0, Tooling 0.10.6 and YAML 0.1.1 are published. Both the portable core and desktop client use that public baseline, without development flags or edited dependencies. The shared renderer handles the public front-matter block kind directly.

## Checks

Run `python3 scripts/verify-core-boundary.py`, `swift test --jobs 2`, and `scripts/build-ipad.sh`. Use the documented simulator destination and `test` action for the native document workflow. Core-only smoke tests import no UI module and exercise storage, encoding, previews and Unicode-safe coalesced transitions.

## Initial core-split validation

On 2026-12-09, the complete macOS suite passed 398 tests, including five core-only tests. The iPad app built for iOS Simulator, and its create/edit/preview/repair/save/reopen UI test passed on the iPad Pro 11-inch (4th generation), iPadOS 17.0 simulator with Xcode 16.4. The debug macOS app bundle assembled and passed signature verification; the experiment CLI still reports version 0.41.0.

No physical-device installation was performed. Use the existing signing-team build command in the iPad guide for a paired device. At that increment, changes remained local and uncommitted; no package releases or repository pushes were made for the core split. See [release consolidation](ReleaseConsolidation.md) for the later public package handoff.
