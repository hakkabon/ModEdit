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

The bundled grammar supports empty formal and actual parameter lists. Paste
`program Demo; procedure Tick(); begin end; begin Tick() end.` to try the
small syntax extension and definition navigation. Its implementation required
no runtime Swift changes. `PascalEmptyParameterListTests` and
`PascalAuthoringTrialTests` retain malformed/recovery/provider coverage.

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

General unresolved-name/type checking, enumeration binding, rename, formatting,
compilation and execution remain outside the compact profile. See the
[maintenance assessment](../../Docs/PascalArchitectureTrial.md) before treating
this as proof of a complete Pascal environment.

## Record-field navigation trial

Open `Records.pas`. Go to Definition on `a.Value` should select `Left.Value`;
on `b.Value` it should select `Right.Value`. The same distinction holds for
`destination.Value` and `source.Value` inside `CopyValue`. The `Alias` type and
`container.Child.Value` chain should lead to the original `Left.Value` field.
The provider also supplies field hover/reference queries with distinct record
identities. The native editor currently exposes Complete and Go to Definition;
provider support does not imply a native hover/reference command. A read-only
CST inspector is available separately.

Navigation supports fixed fields, inline records, aliases, nested selectors
and record-typed value or `var` parameters. Receiver completion and explicit
array/pointer traversal are also available. Variant arms, `with` and general
type checking remain unsupported. On malformed source,
field bindings now remain available when bounded parser recovery succeeds;
shared Parser source mapping translates repaired positions to original source.
Lexical errors or failed recovery still clear them; stale targets are not kept.

### Recovery navigation check

With `Records.pas` open, remove the final period, then use Go to Definition on
`a.Value` or `container.Child.Value` while Problems still shows the missing
period. Both should retain their original declaration targets. Apply the
suggested fix and repeat navigation. You can also try a missing record `end`
or an extra `+` between `.` and `Value`: where recovery succeeds, removed or
inserted tokens must not shift the revealed source range.

## Arrays and pointers

Open `TypedAccess.pas` and use Go to Definition on `Value` in `items[i].Value`,
`node^.Value`, `grid[i,j].Value` and `grid[i][j].Value`. All lead to `TItem.Value`.
The same provider supplies hover and references. There is no new inspector or
Pascal-specific editor command. This is a navigation fixture, not a runnable
program: indices/pointers are not initialized and execution is not offered.

Aliases, nested/multidimensional arrays, arrays of pointers, pointers to arrays
and recursive record pointers use the same typed-selector projection. Index
bounds/types and pointer validity are not checked. Invalid selector kinds/arity
return no field target. Receiver-aware completion uses the same policy; full
type checking remains outside this profile.


Receiver-aware completion trial: in `TypedAccess.pas`, place the caret after
`items[i].` or `node^.` (or type `Va`) and invoke the editor's completion command.
Only the receiving record's `Value` field should be offered. Accept it through
the normal completion command. An invalid receiver such as `node.` should offer
no members, and ordinary completion outside a selector should still offer
visible names and keywords. ModEdit uses published Pascal-LanguageKit through its normal dependency.


Semantic diagnostic trial: change a `Value` selector in `TypedAccess.pas` to
`Missing`, keeping the syntax valid. For a known fixed-record receiver the
Problems pane should show one unknown-field error over that name, with no
invented recovery action. Select `Missing`, invoke member completion and choose
`Value`; the problem should clear. Remove the final period to test the deliberate
recovery gate: syntax problems remain visible, but the new semantic error is
suppressed until syntax is restored. ModEdit uses published Pascal-LanguageKit
0.10.13 through its normal dependency.

## Declaration-order correction loop

Open `DeclarationOrder.pas`, or paste its contents into a Pascal document.
The misplaced `var` section should produce one focused Problem automatically.
Select `Value` in `items[1].Value` and try Complete and Go to Definition: both
remain available without accepting the invalid program or moving its source.
Move the `var` section before `procedure Initialize`; the order Problem should
clear. Change the selected field to `Missing` to see an ordinary unknown-field
Problem, then select it and use Complete → Value to clear it. Save and reopen
to verify the corrected source. An unfinished declaration section still stops
continuation conservatively; there is no guessed relocation repair.

The automatic window regression covers opening and pasting the original,
continued queries, correction, and completion-based repair at current revisions.
ModEdit uses published Earley-Parser 0.10.9 and Pascal-LanguageKit 0.10.13;
no local overrides are required.

## Missing colon inside a misplaced section

With published Pascal 0.10.13 / Earley 0.10.9, open `MissingColon.pas`.
Problems should contain the order error at `var` and a missing-colon error before
`integer`. Only the latter has a concrete `:` fix and inline ghost. Apply that
fix: the order error stays, source remains in place, and Go to Definition on
the body use of `count` becomes available. Undo restores both errors; an old
fix must not apply to the new revision. Move the now complete `var` section
before `procedure P` to clear the final error.

The colon feature needs no local override. The separate Pascal 0.10.14 candidate
adds missing-`of` case-statement recovery through the same existing repair path.
