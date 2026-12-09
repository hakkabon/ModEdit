# Versioning and releases

ModEdit keeps one version source and one release tag per public state. This
document describes where the version lives, what is generated from it, how the
ecosystem tag graph is checked, and what must happen before a release is called
truthful.

## Source of truth

[`Version.json`](../Version.json) is the only place a ModEdit version is chosen.

```json
{
  "marketingVersion": "0.41.0",
  "buildNumber": 4100,
  "channel": "development"
}
```

`marketingVersion` must be `MAJOR.MINOR.PATCH` and must match the git tag when a
release is tagged. `channel` is `development`, `beta`, or `release`.

The build number is derived from the marketing version:

```
build = major * 10000 + minor * 100 + patch
```

So `0.41.0` is build `4100`, `0.41.1` is `4101`, and `0.42.0` is `4200`. The
formula keeps the bundle version monotonic without a second counter to maintain.
A minor or patch component above 99 would collide; that is intentionally
rejected.

## Generated artifacts

`scripts/version.sh sync` mirrors `Version.json` into:

| Artifact | Field |
|---|---|
| `Sources/ModEditCore/Version.swift` | `ModEditVersion.marketing`, `.build`, `.channel` |
| `Sources/ModEditApp/Resources/Info.plist` | `CFBundleShortVersionString`, `CFBundleVersion` |
| `iPad/Info.plist` | `CFBundleShortVersionString`, `CFBundleVersion` |
| `README.md` | the `<!-- VERSION -->…<!-- /VERSION -->` marker |

The generated files are committed. `scripts/version.sh check` fails if any of
them is stale, and CI runs it on every push and pull request. The app's standard
About panel reads the bundle plist; `modedit-experiment --version` reads the
Swift constant.

## Commands

```sh
scripts/version.sh                  # 0.41.0 (build 4100, development)
scripts/version.sh show --marketing # 0.41.0
scripts/version.sh show --json      # machine-readable
scripts/version.sh check            # verify generated metadata
scripts/version.sh sync             # regenerate generated metadata
scripts/version.sh bump patch       # 0.41.0 -> 0.41.1, then sync
scripts/version.sh set 0.42.0       # explicit version, then sync
scripts/version.sh verify-tag       # HEAD tag must equal Version.json
scripts/version.sh tag              # create an annotated release tag
```

`version.sh tag` refuses to run on a dirty tree, refuses to overwrite an existing
tag, and re-runs the consistency check first. It does not push; that remains an
explicit `git push origin <tag>`.

## Release tagging

Tags are bare annotated versions (`0.41.0`, not `v0.41.0`), matching the existing
history. A release follows the ecosystem order:

1. foundations (Grammar, Lexer, Parser, Incremental-Parsing);
2. parser engines;
3. tooling and Compiler;
4. language kits;
5. products (ModEdit, Grammar-REPL, Grammar-Workbench).

The tag must point at a commit whose tree is exactly the released state. Tagging
a dirty working tree, or tagging a commit that differs from the built artifact,
is not a release.

## Ecosystem tag graph

[`Release/EcosystemVersions.json`](../Release/EcosystemVersions.json) records the
published ecosystem tags, including language kits and rendering support. The
component list is authoritative. It also records exact pins for external packages
that are not part of the hakkabon tag graph.

The snapshot is a **tag graph**, not a compatibility guarantee. It answers "what
was published?" Grammar-Workbench's `Packaging/EcosystemCompatibility.json` is
the downstream compatibility lock and answers "what has been tested together?"

Check the graph without sibling checkouts (this is what CI runs):

```sh
scripts/verify-ecosystem-versions.sh
```

Check every sibling checkout is exactly at its recorded tag:

```sh
scripts/verify-ecosystem-versions.sh --root /path/to/sibling/checkouts
```

Regenerate the snapshot from the sibling checkouts after a coordinated release:

```sh
scripts/verify-ecosystem-versions.sh --root /path/to/sibling/checkouts --update
```

The script also rejects local filesystem package dependencies and requires every
ecosystem package or external dependency that appears in `Package.resolved` to
resolve to the recorded tag. A direct dependency with no pin is an error; a
transitive package that is not in the current resolution is simply absent from
the check.

### External dependencies

`externalDependencies` records packages that are not part of the hakkabon tag
graph but are required to build ModEdit. Each entry names the SwiftPM identity,
repository URL, exact tag, whether ModEdit declares it directly, and why it is
recorded. The validator:

* requires a direct external dependency to be declared in `Package.swift` as
  `.package(url: ..., exact: ...)`;
* requires every recorded external dependency that appears in
  `Package.resolved` to resolve to the recorded tag and URL;
* fails if the exact pin and the snapshot disagree.

The current entries are:

* **swift-markdown 0.6.0** — the CommonMark/GFM parser behind `RenderedText`.
  It is pinned exactly because 0.7.x raises the minimum Swift tools version to
  6.2, while ModEdit builds with Swift 6.1.
* **swift-cmark 0.9.0** — swift-markdown's C parser dependency. It is recorded
  so that a transitive resolution change is visible instead of implicit.

Markdown-LanguageKit owns the swift-markdown pin and projection tests. After publishing a kit update, resolve the new kit in ModEdit and update this snapshot to match its transitive dependencies.

### Known drift

Known, deliberate mismatches are recorded in `knownModEditDrift` with a reason
and the resolved version. CI warns about them but does not fail; any new
mismatch fails. The current entry is:

* **Incremental-Parsing 0.35.0 vs ModEdit 0.33.0.** The PL/0, CSS, JSON, DOT,
  and Grammar language kits all require `0.33.x`. The `0.33.0` to `0.35.0` diff
  is documentation-only, but SwiftPM cannot resolve the newer tag until those
  kits publish compatible patch releases. Removing this entry is the proof that
  the ecosystem is aligned again.

Compatibility locks in Grammar-Workbench and release manifests in other repositories
have their own owners and validation runs. This snapshot does not establish that
those products use the same revisions. Do not copy historical version lists from
this guide into another product's lock; validate that product independently.

## Clean-checkout verification

CI checks out the repository fresh and builds from the committed manifests; there
are no sibling paths in `Package.swift`. For a local pre-release check that copies
the working tree, excludes build artifacts, and resolves dependencies from a
fresh scratch directory:

```sh
scripts/verify-clean-checkout.sh
```

This is slower than `swift test` because it resolves and builds in a temporary
directory. Run it before a release, not on every edit.

## Release checklist

1. Choose the next version with `scripts/version.sh bump patch` (or `set`) when preparing a new public version.
2. Update `Release/EcosystemVersions.json` and both platform lockfiles if dependencies changed; all required package tags must already be public.
3. Review the [capability matrix](Capabilities.md), regenerate it if needed, and run `python3 scripts/editor-capabilities.py --check`.
4. Run the local checks in [Release consolidation](ReleaseConsolidation.md), including the clean-checkout and iPad builds, before tagging.
5. Commit the reviewed source and generated metadata. Wait for CI: truth, isolated debug tests, release tests/package, and iPad build.
6. Create the annotated tag with `scripts/version.sh tag` and push it explicitly.
7. Run `scripts/version.sh verify-tag` and confirm the tag job's packaged artifact matches that version.
8. Publish release notes naming the exact dependency baseline and any known drift.

For a coordinated ecosystem release, also use
`scripts/verify-ecosystem-versions.sh --root ...` to check sibling tags. Ordinary
ModEdit release checks validate the committed public resolution without requiring
all development checkouts to be at the latest ecosystem tag.

The goal is not ceremony. It is that a user, contributor, or packager can answer
"what version is this, what does it depend on, and was that combination tested?"
from the repository alone.
