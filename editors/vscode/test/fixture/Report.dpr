program Report;

{$APPTYPE CONSOLE}

uses
  System.SysUtils,
  System.Generics.Collections,
  Shapes in 'Shapes.pas';

procedure Run;
begin
  var Items := TObjectList<TShape>.Create;
  try
    Items.Add(TCircle.Create(1));
    Items.Add(TSquare.Create(2));
    var Total := TotalArea(Items);
    var Big := if Total > 5 then 'big' else 'small';
    Writeln(Big, ' ', Items[0].Describe(3), ' ', Items.First.Name);
    var Text := '''
      a multiline string
      with TCircle inside
      ''';
    if Items.Count is not Integer then
      Writeln(Text);
  finally
    Items.Free;
  end;
end;

begin
  Run;
end.
