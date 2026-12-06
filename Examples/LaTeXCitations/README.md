# Citation editing trial

1. Open `main.tex` in ModEdit. Put the caret on either citation key and invoke
   Go to Definition. The corresponding key in `references.bib` is selected.
2. Rename a bibliography key without saving. The TeX window reports an unresolved
   citation on its next project check; Undo restores resolution.
3. Duplicate an entry key. Its uses become ambiguous and navigation declines to
   choose an arbitrary declaration.
4. Delete the final two braces of a bibliography field/entry. Problems supplies
   a combined closing repair; applying it is one undoable source edit.

The reference list is not typeset by ModEdit. This sample exercises source
editing, diagnostics, recovery and cross-document navigation.
