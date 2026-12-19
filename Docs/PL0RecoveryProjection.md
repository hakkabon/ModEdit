# PL/0 CST and recovery projection

The language-neutral mechanics now live in Parser:

- CST terminal assembly, including missing/skipped dispositions and stable
  same-offset ordering;
- recovery action ranges;
- recovery event assembly and expectation/diagnostic association.

`PL0ParseProducts.swift` retains compatibility aliases and thin delegates. The
kit owns PL/0 identity spelling, display names, unit repair costs and its existing
token-based insertion-position policy. LL-Parsing remains responsible for cached
rule regions and replay; no cache algorithm is duplicated or moved into ModEdit.

This removes 59 net lines from the kit without changing its public convenience
initializers. Parser tests also exercise another token type with integer IDs.

## Release handoff

ModEdit uses published Parser 0.12.4 and PL0-LanguageKit 0.18.4 through normal
SwiftPM dependencies. The temporary local overrides have been removed.
