# Current release consolidation

This is the validation checklist for the current ModEdit development state,
**0.41.0 (build 4100)**. Consolidation does not create a tag, publish an app, or
change the version channel. A public release still requires the explicit
version/tag workflow in [Versioning](Versioning.md).

## Reproducible dependencies

`Package.swift` uses public GitHub requirements and `Package.resolved` records
exact revisions. Markdown 0.2.0, Language-Tooling 0.10.6, YAML 0.1.1 and Org 0.1.1
are available without development flags or local package edits. YAML remains an
embedded Markdown metadata profile rather than a standalone document format.

The ecosystem audit retains one documented exception: ModEdit resolves
Incremental-Parsing 0.33.0 while the ecosystem snapshot records 0.35.0. The
snapshot explains the dependent kits' compatibility constraints. This increment
does not migrate or publish those packages. See
[the version snapshot](../Release/EcosystemVersions.json).

## Capability contract

[EditorCapabilities.json](../Release/EditorCapabilities.json) records the twelve
installed desktop formats. `ReleaseCapabilitiesTests` checks registry coverage,
preview availability, hybrid editing, diagnostics, recovery, semantics and
formatting. The [capability reference](Capabilities.md) is generated from that
snapshot so documentation and regression expectations have one source.

When changing a provider or format:

1. Update the snapshot to describe the intended product behavior.
2. Run `python3 scripts/editor-capabilities.py`.
3. Run the capability test and the affected behavioral tests.

Provider capabilities describe supported profiles, not complete language
standards or universal LSP support. The native iPad client now supports Markdown and DOT authoring; see [the adoption guide](iPadMarkdown.md).
Neither a shared core nor a successful Simulator build implies feature parity.

## Validation commands

```sh
scripts/version.sh check
scripts/verify-ecosystem-versions.sh
python3 scripts/verify-core-boundary.py
python3 scripts/editor-capabilities.py --check
scripts/verify-clean-checkout.sh
scripts/build-ipad.sh
python3 scripts/verify-kit-app-resources.py
```

The clean-checkout script copies the working tree without `.git`, `.build`,
`.swiftpm`, `Packages`, distribution artifacts or iPad build products. It uses a
fresh scratch directory, requires resolution to reproduce the committed lock,
and builds/tests with `--force-resolved-versions`. This catches reliance on local
package edits and unpublished dependency APIs. Shared download/compiler caches
may still be used; this is an isolated source/build check, not an offline test.

CI runs version, dependency, core-boundary and capability-document checks, the
isolated debug build/tests, optimized tests and packaging, and a generic iPad
Simulator build and native Markdown/DOT workflow tests with lockfile-drift
detection. Physical-device testing remains separate, as documented in the
[iPad guide](../iPad/README.md).

## Self-contained app resources

The app copies every compiled SwiftPM resource bundle, including language-kit
grammars, into `Contents/Resources`. `verify-app-resources.py` checks each file
against the build product before signing. This matters because SwiftPM can find
an omitted bundle through an absolute development build path, hiding a broken
archive during local testing. The package script verifies ZIP integrity, then extracts the archive and checks
its resource payload and strict signature.

`verify-kit-app-resources.py` builds a tiny provider client from the exact public
revisions in ModEdit's lock, packages it as a signed app, hides the entire build
directory, and analyzes a document through each grammar-resource kit. This
catches generated accessor fallbacks that file-copy checks alone cannot detect.
The `--staged-root` option is only for validating unpublished package fixes and
never modifies ModEdit's dependency configuration.

### Published package handoff

The app-resource fixes are published as PL0-LanguageKit **0.16.5** and
BibTeX-LanguageKit, YAML-LanguageKit, AsciiDoc-LanguageKit and Org-LanguageKit
**0.1.1**. The kits prefer the standard application resource directory and retain
the normal SwiftPM fallback for command-line clients. ModEdit requires the four
direct package updates and records the transitive YAML update in its lockfile.
The ecosystem snapshot and both platform lockfiles identify the public baseline.

## Release handoff

Before tagging, review the validation results, confirm the exact source commit,
and follow the version/tag checklist. Keep generated capability documentation,
both platform lockfiles, and any intentional dependency exception in version
control. Do not package temporary dependency overrides. Commit/push/tag operations
remain explicit steps; the verification commands do not perform them.

## Initial consolidation validation — 2026-12-09

- Isolated public-dependency debug build: passed, with an unchanged lockfile.
- Full isolated debug suite: 402 tests passed.
- Full optimized suite: 402 tests passed.
- Generic iPad Simulator build: passed; no device/UI retest is claimed here.
- Version, dependency, capability-document and core-boundary checks: passed.
- Resource-copy checker: accepts complete payloads and rejects missing/corrupt files.

The original staged resource candidates passed their package suites (PL/0:
100 Swift Testing cases plus its XCTest bridge; BibTeX: 7; YAML: 6; AsciiDoc: 9;
Org: 9). The publication handoff is complete. Final public-baseline validation
results are recorded below.

## Published package validation — 2026-12-09

- Both platform lockfiles record PL/0 0.16.5 and BibTeX/YAML/AsciiDoc/Org 0.1.1.
- The published resource-loading implementations match the tested candidates.
- A fresh source copy resolved the committed public lock unchanged, built, and
  passed all **402 editor tests** without package edits.
- The default installed-app probe passed using the exact public revisions:
  all five grammars loaded after the entire build directory was hidden.
- The native iPad Simulator build passed with the same five package revisions.
- The optimized app and ZIP were rebuilt. Resource inventories before packaging
  and after extraction matched **6 bundles / 9 files**; strict signing checks
  passed on the extracted app.
- Version, capability, core-boundary and ecosystem checks passed, retaining only
  the documented Incremental-Parsing 0.33.0/0.35.0 exception.

Local artifact: `dist/ModEdit-0.41.0-macos.zip` (x86_64).
SHA-256: `c6de7828897c86ab51327e5a488ddfc45c7b135cd6c87d0cdddb0637b2f7b842`.
The version remains 0.41.0, build 4100, development channel. This handoff does not
commit, push, tag or publish ModEdit.
