program RecordNavigation;
{ Left and Right intentionally share a field name. Follow each Value use. }
type
  Left = record Value: integer end;
  Right = record Value: integer end;
  Alias = Left;
var
  a: Alias;
  b: Right;
  container: record Child: Alias end;

procedure CopyValue(var destination: Alias; source: Right);
begin
  destination.Value := source.Value
end;

begin
  a.Value := b.Value;
  container.Child.Value := a.Value;
  CopyValue(a, b)
end.
