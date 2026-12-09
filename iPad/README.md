# Native iPad prototype

This DOT editor uses SwiftUI's document browser and a UIKit source editor.
Open a `.dot` or `.gv` text file from Files, edit it, inspect Problems,
apply a proposed repair, and save through the native document interface.
The document browser also creates a new graph. New files use UTF-8; opened files retain their detected encoding and byte-order mark.
The browser allows existing files regardless of their registered file type;
opening uses the shared TextIO decoder before treating the text as DOT.

The toolbar's Export menu writes the current graph as a self-contained HTML
page or a Letter-size vector PDF. Export is enabled only while the graph
matches the current source revision, so a stale preview cannot be exported by
accident. HTML uses the same `DOTSVG` projection as the macOS DOT export. PDF
uses `DOTPDFRenderer`, which draws the shared `DOTPreviewDrawing` with Core
Graphics and Core Text and scales large graphs to fit the printable area.

Diagnostics and highlighting use `LanguageToolingDocument` with
`DOTProvider`. Graph projection uses `DOTProviderSession`. The app links the local ModEdit package's `ModEditCore` product. Graph layout, SVG/PDF export, text storage and encoding are compiled once in that core; the Xcode project no longer compiles individual macOS source files. The preview calls Swift-Layout's native layout engine through the core.
The app shows the source and graph side by side at regular widths and stacks
them in narrow windows. Preview and Problems can each be hidden.

## Build

The prototype requires iPadOS 17 or newer and Xcode 16.3 or newer.

```sh
scripts/build-ipad.sh
```

DOT-LanguageKit 0.2.5 and Language-Tooling 0.10.5 declare iOS 14 support.
The app targets iPadOS 17. Xcode and the build script now build the package
graph using its declared deployment minima.

The UI test creates a document, types a graph, verifies the preview and the
enabled Export menu, removes a closing brace, applies the suggested repair, and
reopens the saved file. Run it on an installed iPad simulator with its device
identifier.

```sh
scripts/build-ipad.sh 'platform=iOS Simulator,id=YOUR-IPAD-SIMULATOR-ID' test
```

The Xcode project is `iPad/ModEdit-iPad.xcodeproj`. Dependencies resolve
from the local ModEdit package and its GitHub dependencies. Existing staged language-kit overrides remain development inputs until their separate release handoff. The script builds an ad-hoc-signed Simulator app at
`iPad/DerivedData/Build/Products/Debug-iphonesimulator/ModEdit-iPad.app`.
For a physical iPad, use your development team identifier and the device
identifier shown by Xcode. The script selects the device SDK and automatic
development signing.

```sh
MODEDIT_SIGNING_TEAM=YOUR_TEAM_ID scripts/build-ipad.sh \
    'platform=iOS,id=YOUR_IPAD_DEVICE_ID' test
```

Use `build` as the second argument to build without running the test.
The device must be paired with Xcode, unlocked, and have Developer Mode
enabled. Automatic signing requires an Apple development account configured
in Xcode. In Xcode's Signing & Capabilities pane, select the same team when
building directly from the project.

Set `MODEDIT_DERIVED_DATA` to reuse a build directory at a different path.

The preview supports the same DOT subset and graph limits as the macOS editor.
During invalid edits the previous graph remains visible. Source links and
suggested fixes apply only to the source revision they describe.

## Verification

The app built with the iOS 18.5 SDK using published dependency tags and their
declared platform minima. No deployment-target override is required.

The complete create, edit, preview, repair, save, and reopen UI test passed on
an iPad Air (4th generation) running iPadOS 27.0.1 and an iPad Pro 11-inch
simulator running iPadOS 17. The test handles both document launch screens.

Language-Tooling's 19 tests, DOT-LanguageKit's 4 tests, and ModEdit's macOS DOT
layout regression passed with the compatibility patches.

### Shared-core adoption

The core-split increment passed the create/edit/preview/repair/save/reopen UI test on the iPad Pro 11-inch (4th generation), iPadOS 17.0 simulator using Xcode 16.4. The shared core also passed its macOS regression suite. See [module ownership and current scope](../Docs/CoreSplit.md). The iPad UI remains DOT-focused; the shared core now supplies the substrate for adopting additional providers without copying desktop source files.
