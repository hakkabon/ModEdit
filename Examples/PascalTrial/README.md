# Pascal architectural trial

Open `ScopedCounter.pas` in ModEdit and choose Pascal if needed. Source stays in
the ordinary editor; there is no rendered preview or compiler/debug pane.

1. Put the caret on `Count` in `Count := Value` and use Go to Definition. It
   should select the local declaration inside `Increase`.
2. Do the same in the main program's final `Count + Step`. It should select the
   global declaration. Completion inside `Increase` includes `Value`; outside it
   that parameter is absent.
3. Delete the heading semicolon after `ScopedCounter`. In Problems, apply its
   suggested insertion. Undo should restore the problem. An old fix must not
   apply after another edit.
4. Save as a `.pas` file and reopen it; the same format and source should return.

The kit's `PascalAuthoringTrialTests` also exercise missing `)`/`]`, EOF repairs,
Unicode source positions, and a small optional empty-argument-list dialect.
Run them in Pascal-LanguageKit with `swift test --filter PascalAuthoringTrialTests`.

The dialect exercise changes these two grammar fragments in memory:

```diff
-LEFT_PAREN actual_parameter_list RIGHT_PAREN
+LEFT_PAREN [ actual_parameter_list ] RIGHT_PAREN
```

They occur in `procedure_statement` and `function_designator`. A program using
`Tick()` then parses and retains definition navigation without changing a Swift
lexer, parser, semantic implementation or editor. The bundled core grammar is
unchanged; the test is an isolated maintenance exercise, not a Free Pascal claim.

The grammar itself has one owner: Pascal-LanguageKit's
`Sources/PascalLanguage/Resources/Pascal.grammar`. It is deliberately not copied
into this example directory. To try resource edits locally, use SwiftPM's normal
editable dependency mode in ModEdit:

```sh
swift package edit pascal-languagekit --path ../Pascal-LanguageKit
swift test --filter PascalEditorTrialTests
```

After editing the kit's resource, rebuild/relaunch ModEdit. This is not live
Pascal grammar hot reload. Remove the temporary override with
`swift package unedit pascal-languagekit --force`; the external kit directory is
retained. Ordinary builds use the published GitHub dependency.

Unresolved names, type checking, record-field/enumeration binding, rename,
formatting, compilation and execution are outside this first trial. See the
[maintenance assessment](../../Docs/PascalArchitectureTrial.md) before treating
this as proof of a complete Pascal environment.
