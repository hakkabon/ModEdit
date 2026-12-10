# LaTeX grammar adoption

Decision for this release (2026-12-10): retain the existing
`LaTeXLanguage.LaTeXParser` production path. The grammar-driven LL parser remains
an experiment owned by LaTeX-LanguageKit. ModEdit does not select a second parser
or duplicate its recovery policy.

The [kit's adoption report](https://github.com/hakkabon/LaTeX-LanguageKit/blob/main/Experiments/LaTeXCore/AdoptionDecision.md)
records the candidate corpus, repeated measurements, source fingerprints and
remaining gates. In a sibling development checkout it is located at
`../LaTeX-LanguageKit/Experiments/LaTeXCore/AdoptionDecision.md`. The report must
be published with the kit before the GitHub link is available.

## What the editor measurement establishes

The optimized 64 KiB LaTeX editing-loop benchmark measured both early and late
edits. Worst p95 across those positions was 42.7 ms for source draw, 249.0 ms
for Problems, and 398.4 ms for preview. All met the trial's respective
50/350/500 ms budgets. Problems and preview include the normal debounce;
20 of 60 edits published each result, while all 60 source updates were drawn.
These are measurements of the current production engine on the recorded host,
not a guarantee for every document or device.

Run the benchmark from ModEdit, without simultaneous builds or measurements:

```sh
swift test -c release --jobs 2 --filter '^$'
MODEDIT_BENCHMARK=1 swift test -c release --skip-build \
  --filter measureWindowEditingLoop > /tmp/latex-window.log 2>&1
```

Then run the adoption campaign in the sibling kit using a new output directory:

```sh
python3 Scripts/latex-adoption.py --output /tmp/latex-adoption-new \
  --window-log /tmp/latex-window.log
```

## What is required before switching

The candidate must preserve the scope of following prose after interrupted
math environments, not merely retain its text somewhere in a recovered tree.
Its large-document parser updates must meet the recorded latency policy.
Shared LL recovery and reuse belong in LL-Parsing; TeX environment-name and
paragraph policy belong in LaTeX-LanguageKit.

The kit must also project the grammar CST into the production `LaTeXSyntax`
contract with source/trivia fidelity. Consumer tests must cover rendered editing,
preview, outline, structural selection/folding, labels, citations and recovery
edits. Only then can the candidate run through the same native window benchmark.
A generic LL tree and a fast parser-only result cannot establish that parity.

The current experiment improves paragraph/CRLF boundaries, protected inline
verbatim and command recognition, and source edits for missing named closers.
Those experimental improvements do not change ModEdit's production engine or
imply full TeX conformance. No new package version is required for this decision;
ModEdit continues to consume its normal public LaTeX-LanguageKit dependency.
