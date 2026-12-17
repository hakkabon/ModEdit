# DOT rendering ownership

DOT preview and export use package-owned rendering. ModEdit hosts the result;
it does not translate graph geometry into Canvas, SVG or PDF commands.

| Owner | Responsibility |
| --- | --- |
| DOT-LanguageKit / `DOTLanguage` | Parse DOT, report errors, extract supported `DOTGraph` and source ranges. |
| DOT-LanguageKit / `DOTRendering` | `DOTLayout` adapts that graph to the layout engine; `DOTDrawing` associates generic scene IDs with original source nodes. Label truncation and DOT layout direction belong here. |
| Swift-Layout / `SwiftLayout` | Native layout wrapper and canonical `LayoutRouteGeometry`, shared with its existing coordinator view. |
| Swift-Layout / `SwiftLayoutRendering` | Language-neutral `GraphDrawing`, native `GraphDrawingView`, SVG body and single-page PDF export. |
| ModEdit AppKit / iPad | Debouncing, cancellation and revision checks, source selection, scrolling, resource limits, page security/theme, export metadata and dialogs. |

Both clients supply clickable node content to `GraphDrawingView`. The scene's
labels are bounded for display; `DOTDrawing.sources` retains the full original
labels and parser-owned ranges for accessibility and source selection. Scene IDs
are local to a drawing, not persistent document identities. A stale preview may
remain visible while source is broken, but cannot navigate using outdated ranges.

There is one interpretation of explicit native line/cubic segments. Canvas, SVG
and PDF consume it; the existing Swift-Layout coordinator keeps its legacy
point-only fallback for manually constructed routes. Discontinuous segments start
new subpaths. Cycles, parallel edges and self-loops retain engine edge IDs, rather
than matching labels by endpoint pairs.

`ModEditCore` no longer depends on DOT or Swift-Layout. UI rendering products are
explicit dependencies of the AppKit and iPad clients. The DOT parser target has
no layout or UI dependency; SwiftPM still resolves package-level dependencies,
including Layout, when resolving DOT-LanguageKit. The new rendering product
requires the package's iOS minimum to rise from 14 to 15 (ModEdit requires 16).

## Local integration and release handoff

The extraction introduces products absent from the published tags. Development
currently uses SwiftPM edits of DOT-LanguageKit and Swift-Layout. Do not remove
those edits or publish ModEdit's integration before publishing the packages.
No package has been published by this increment.

Suggested order:

1. Release Swift-Layout 0.0.8, retaining its native Layout 0.0.7 binary dependency.
2. Set DOT-LanguageKit's Swift-Layout minimum to 0.0.8 and release DOT-LanguageKit
   0.3.0 (new optional rendering product and iOS deployment change).
3. Set ModEdit's manifest, iPad project and `Release/EcosystemVersions.json` to
   those releases; unedit both packages, resolve and verify clean standalone
   builds. Preserve the resolved public revisions rather than using local tags.

Until then the existing version requirements describe published releases, not a
claim that those releases contain the new products. Local edits supply them.
For iPad candidate validation, an external temporary Xcode workspace references
the iPad project and both local packages; it does not change their Git remotes or
publish temporary tags.

## Verification

Swift-Layout owns canonical-route and SVG/PDF tests, including disjoint curves,
negative coordinates, escaping, selectable PDF text, page margins and metadata.
DOT-LanguageKit owns adaptation tests, source identity, labels, parallel/cyclic
edges, self-loops, direction, budgets, cancellation and real-layout PDF checks.
ModEdit retains preview revision/selection, invalid input, source limit and HTML
page-policy integration tests. Run `swift test` in each repository and
`python3 scripts/verify-core-boundary.py` in ModEdit; also build the iPad consumer
against the candidate package products before release.

Validated in this increment: 36 Swift-Layout tests, 10 DOT-LanguageKit tests,
463 editor tests and a final five-test DOT integration rerun. The iPad simulator
app builds for arm64 and x86_64 against the local candidates. Existing native
rendering snapshots remain unchanged. This is build/test evidence, not a claim
of manual visual validation on an iPad device.
