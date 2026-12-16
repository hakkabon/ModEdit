program DeclarationOrder;
type
  TItem = record Value: integer end;
  TItems = array[1..2] of TItem;
procedure Initialize;
begin
end;
{ This section deliberately belongs before Initialize. }
var
  items: TItems;
begin
  items[1].Value := 1
end.
