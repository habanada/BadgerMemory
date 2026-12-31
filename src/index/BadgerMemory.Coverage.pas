{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Measures how many names of a project the resolver finds a declaration for, and lists the ones it misses.
unit BadgerMemory.Coverage;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections, System.Generics.Defaults;

function CoverageReport(const AFolder: string; AMaxShown: Integer): string;

implementation

uses
  System.Diagnostics, BadgerMemory.Ast, BadgerMemory.Model, BadgerMemory.Workspace, BadgerMemory.Resolver;

function CoverageReport(const AFolder: string; AMaxShown: Integer): string;
var
  Workspace: TWorkspace;
  Resolver: TResolver;
  Model: TUnitModel;
  Missed: TDictionary<string, Integer>;
  Examples: TDictionary<string, string>;
  Output: TStringBuilder;
  Found, Unknown, Units: Int64;
  Watch: TStopwatch;
  AFile: string;
begin
  Found := 0;
  Unknown := 0;
  Units := 0;
  Workspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(AFolder));
  Resolver := TResolver.Create(Workspace);
  Missed := TDictionary<string, Integer>.Create;
  Examples := TDictionary<string, string>.Create;
  Output := TStringBuilder.Create;
  try
    Watch := TStopwatch.StartNew;
    Resolver.OnUnresolved :=
      procedure(ANode: TNode)
      var
        Key: string;
        Count: Integer;
      begin
        Inc(Unknown);
        Key := LowerCase(ANode.Name);
        if not Missed.TryGetValue(Key, Count) then
        begin
          Count := 0;
          Examples.Add(Key, Format('%s(%d,%d)', [Model.FileOf(ANode.FileIndex), ANode.Line, ANode.Col]));
        end;
        Missed.AddOrSetValue(Key, Count + 1);
      end;
    for AFile in Workspace.RootFiles do
    begin
      Model := Workspace.ModelOfFile(AFile);
      if Model = nil then
        Continue;
      Inc(Units);
      try
        Resolver.Walk(Model,
          procedure(const AOccurrence: TOccurrence)
          begin
            if not AOccurrence.IsDeclaration then
              Inc(Found);
          end);
      except
        on E: Exception do
          Output.AppendLine(AFile + ': ' + E.ClassName + ' ' + E.Message);
      end;
    end;
    var Names := Missed.Keys.ToArray;
    TArray.Sort<string>(Names, TComparer<string>.Construct(
      function(const ALeft, ARight: string): Integer
      begin
        Result := Missed[ARight] - Missed[ALeft];
      end));
    for var I := 0 to High(Names) do
      if I < AMaxShown then
        Output.AppendLine(Format('%6d  %-28s %s', [Missed[Names[I]], Names[I], Examples[Names[I]]]));
    var Total := Found + Unknown;
    if Total = 0 then
      Total := 1;
    Output.AppendLine(Format('%d files, %d names resolved, %d unresolved (%.2f %% resolved), %.1f s',
      [Units, Found, Unknown, Found * 100 / Total, Watch.Elapsed.TotalSeconds]));
    Result := Output.ToString;
  finally
    Output.Free;
    Examples.Free;
    Missed.Free;
    Resolver.Free;
    Workspace.Free;
  end;
end;

end.
