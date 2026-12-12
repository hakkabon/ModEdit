program TypedAccess;
{ Navigation only: this example is not executed; node has no runtime allocation. }
type
  TItem = record Value: integer end;
  PItem = ^TItem;
  TItems = array[1..3] of TItem;
  TGrid = array[1..2,1..3] of TItem;
var
  items: TItems;
  grid: TGrid;
  node: PItem;
  i,j: integer;

begin
  items[i].Value := node^.Value;
  grid[i,j].Value := grid[i][j].Value
end.
