{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Measures for how many names of a project a declaration is found, and lists the ones without. Every identifier of
// the active source counts, whether or not the resolver noticed that it failed.
unit BadgerMemory.Coverage;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections, System.Generics.Defaults;

function CoverageReport(const AFolder: string; AMaxShown: Integer): string;

implementation

uses
  System.StrUtils, System.Diagnostics, BadgerMemory.Lexer, BadgerMemory.Preprocessor, BadgerMemory.Model,
  BadgerMemory.Workspace, BadgerMemory.Resolver;

const
  // Words that are part of the syntax in their places, not names.
  Directives: array[0..46] of string = ('absolute', 'abstract', 'assembler', 'at', 'automated', 'cdecl', 'contains',
    'default', 'delayed', 'deprecated', 'dispid', 'dynamic', 'experimental', 'export', 'external', 'far', 'final',
    'forward', 'helper', 'implements', 'index', 'inline', 'local', 'message', 'name', 'near', 'nodefault', 'noreturn',
    'on', 'operator', 'out', 'overload', 'override', 'pascal', 'platform', 'private', 'protected', 'public',
    'published', 'register', 'reintroduce', 'safecall', 'static', 'stdcall', 'stored', 'strict', 'virtual');
  MoreDirectives: array[0..10] of string = ('read', 'write', 'readonly', 'writeonly', 'reference', 'requires',
    'sealed', 'varargs', 'winapi', 'library', 'align');

function CoverageReport(const AFolder: string; AMaxShown: Integer): string;
var
  Workspace: TWorkspace;
  Resolver: TResolver;
  Missed: TDictionary<string, Integer>;
  Examples: TDictionary<string, string>;
  Known: TDictionary<Int64, Boolean>;
  Output: TStringBuilder;
  Found, Unknown, Units: Int64;
  Watch: TStopwatch;
  AFile: string;

  procedure Miss(const AName: string; ALine, ACol: Integer);
  var
    Key: string;
    Count: Integer;
  begin
    Inc(Unknown);
    Key := LowerCase(AName);
    if not Missed.TryGetValue(Key, Count) then
    begin
      Count := 0;
      Examples.Add(Key, Format('%s(%d,%d)', [AFile, ALine, ACol]));
    end;
    Missed.AddOrSetValue(Key, Count + 1);
  end;

  // Every identifier of the file itself that is a name: no unit names, directives or assembler.
  procedure Check(ASource: TPreprocessed);
  var
    I: Integer;
    Token: TToken;
    InAsm, InUnitNames: Boolean;
  begin
    InAsm := False;
    InUnitNames := False;
    for I := 0 to ASource.Tokens.Count - 1 do
    begin
      Token := ASource.Tokens[I];
      if InAsm then
      begin
        InAsm := Token.Keyword <> kwEnd;
        Continue;
      end;
      if Token.Keyword = kwAsm then
        InAsm := True
      else if (Token.Keyword in [kwUses, kwUnit, kwProgram]) or Token.Is_('package') or
        Token.Is_('requires') or Token.Is_('contains') then
        InUnitNames := True
      else if InUnitNames and Token.IsSymbol(';') then
        InUnitNames := False;
      if InUnitNames or (Token.FileIndex <> 0) or (Token.Kind <> tkIdentifier) or (Token.Keyword <> kwNone) then
        Continue;
      if Known.ContainsKey(Int64(Token.Line) * 100000 + Token.Col) then
        Inc(Found)
      else if not TResolver.IsIntrinsic(Token.Text) and
        not MatchText(Token.Text, Directives) and not MatchText(Token.Text, MoreDirectives) then
        Miss(Token.Text, Token.Line, Token.Col);
    end;
  end;

begin
  Found := 0;
  Unknown := 0;
  Units := 0;
  Workspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(AFolder));
  Resolver := TResolver.Create(Workspace);
  Missed := TDictionary<string, Integer>.Create;
  Examples := TDictionary<string, string>.Create;
  Known := TDictionary<Int64, Boolean>.Create;
  Output := TStringBuilder.Create;
  try
    Watch := TStopwatch.StartNew;
    for AFile in Workspace.RootFiles do
    begin
      var Model := Workspace.ModelOfFile(AFile);
      if Model = nil then
        Continue;
      Inc(Units);
      try
        Known.Clear;
        Resolver.Walk(Model,
          procedure(const AOccurrence: TOccurrence)
          begin
            if AOccurrence.FileIndex = 0 then
              // A unit name covers several tokens.
              for var I := AOccurrence.Col to AOccurrence.Col + AOccurrence.Len - 1 do
                Known.AddOrSetValue(Int64(AOccurrence.Line) * 100000 + I, True);
          end);
        var Source := Workspace.TokensOf(AFile);
        try
          Check(Source);
        finally
          Source.Free;
        end;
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
    Known.Free;
    Missed.Free;
    Resolver.Free;
    Workspace.Free;
  end;
end;

end.
