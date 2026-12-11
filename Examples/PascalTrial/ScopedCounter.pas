program ScopedCounter;
{ The local Count shadows the global Count; Step is captured from outside. }
const Step = 1;
var Count: integer;

procedure Increase(Value: integer);
var Count: integer;
begin
  Count := Value;
  Count := Count + Step
end;

begin
  Count := 0;
  Increase(Count);
  Count := Count + Step
end.
