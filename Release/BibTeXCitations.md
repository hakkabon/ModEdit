# BibTeX and citation release candidates

The implementation is staged in the development checkouts; nothing is published
by this increment. Publish in this order:

1. New `hakkabon/BibTeX-LanguageKit` repository, version `0.1.0`.
   Source: `/Users/uffe/Documents/ai-coding/codex/BibTeX-LanguageKit`.
2. `LaTeX-LanguageKit 0.4.0`, based on the existing `0.3.0` grammar-experiment
   release (`3cf65ef`). Its manifest consumes BibTeX `0.1.x` by GitHub URL.
3. ModEdit's working changes consume BibTeX `0.1.x` and LaTeX `0.4.x` by GitHub
   URL. After the tags are public, resolve again to update `Package.resolved`
   with the public commits and update the published ecosystem tag snapshot.
   Do not use commits from the temporary test candidates as public pins.

The local release-candidate tests use temporary SwiftPM mirrors only. Restore
any pre-existing mirror configuration after validation; production manifests
must retain their GitHub dependencies. The original editor lockfile is retained
until the public tags exist.

New source tooling includes grammar-driven BibTeX fields/values and normalized
repairs; LaTeX project bibliography loading, key binding and definition targets;
and ModEdit source coloring, Problems, undoable repairs and citation navigation.
`Examples/LaTeXCitations` contains a manual workflow trial. Bibliography
formatting and BibTeX/Biber execution are outside this release.
