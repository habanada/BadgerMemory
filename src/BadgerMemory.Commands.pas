{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// The text answers of the command line and of the MCP tools. They show the relevant part of the sources instead of
// whole files.
unit BadgerMemory.Commands;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections, BadgerMemory.Workspace, BadgerMemory.Features,
  BadgerMemory.Store;

type
  TSession = class
  private
    FRoot: string;
    FDatabase: string;
    FWorkspace: TWorkspace;
    FFeatures: TFeatures;
    FStore: TStore;
    FMaxLines: Integer;
    function GetStore: TStore;
    // The memory of the project if it has one: reading commands create none.
    function ExistingStore: TStore;
    function Relative(const AFile: string): string;
    function Place(const ALocation: TLocation): string;
    procedure AddSource(AOut: TStringBuilder; const ALocation: TLocation);
    function Targets(const AName: string): TArray<TSymbolInfo>;
    function LineOf(const AFile: string; ALine: Integer): string;
  public
    constructor Create(const ARoot, ADatabase: string; AFpc: Boolean = False; const APlatform: string = '';
      const AConfig: string = ''; const AProject: string = '');
    destructor Destroy; override;

    // Each command returns False if nothing has that name.
    function Index(out AText: string): Boolean;
    // The settings that were read from the project files and the IDE.
    function Settings(out AText: string): Boolean;
    function Context(const AName: string; out AText: string): Boolean;
    function Find(const AText_: string; ALimit: Integer; out AText: string): Boolean;
    function References(const AName: string; out AText: string): Boolean;
    function Callers(const AName: string; out AText: string): Boolean;
    function Callees(const AName: string; out AText: string): Boolean;
    function Impact(const AName: string; ADepth: Integer; out AText: string): Boolean;
    function Hierarchy(const AName: string; out AText: string): Boolean;
    function Dependencies(const AUnit: string; out AText: string): Boolean;
    function Outline(const AFile: string; out AText: string): Boolean;
    function Lint(const APath: string; out AText: string): Boolean;
    // Compile errors found without the compiler, in a file or in every file below a folder.
    function Errors(const APath: string; out AText: string): Boolean;
    // Changes the parameters of a routine with its overrides and calls; without AApply only shows the changes.
    function Signature(const AName, AParameters: string; AValues: TStrings; AApply: Boolean; out AText: string): Boolean;
    // Units of a uses clause from which nothing is taken.
    function Unused(const AFile: string; AApply: Boolean; out AText: string): Boolean;
    // Writes code from declarations and uses; AAction names what. Without AApply only the changes are shown.
    function Generate(const AAction, AFile, AName, AText, AOption: string; AApply: Boolean; out AResult: string): Boolean;
    // What a type offers, inherited members included; private ones and those of TObject are left out.
    function Api(const AName: string; out AText: string): Boolean;
    // Errors and findings of the files git reports as changed, and errors of the units that use them.
    function Changed(out AText: string): Boolean;
    // Adds a unit to the uses clause of a file.
    function AddUnit(const AFile, AUnit: string; AImplementation: Boolean; out AText: string): Boolean;
    // Test units that reach the changed units, or those that declare a name, through their uses clauses.
    function Tests(const AName: string; out AText: string): Boolean;
    // Builds a project, keeps the errors in the history and names earlier solutions.
    function Build(const AProject, APlatform, AConfig: string; AIde: Integer; out AText: string): Boolean;
    // Names of a file without a declaration, with the units that declare them.
    function Missing(const AFile: string; out AText: string): Boolean;
    // What stands at "file:line:column".
    function At(const APosition: string; out AText: string): Boolean;
    // Goals, open tasks, rules and decisions.
    function Status(out AText: string): Boolean;
    // What breaks the rules of the project, in one file or in all sources.
    function Check(const AFile: string; out AText: string): Boolean;
    function Notes(const ATarget, AKind: string; out AText: string): Boolean;
    function History(const AFilter: string; out AText: string): Boolean;

    function FullPath(const AFile: string): string;
    property Store: TStore read GetStore;
    property Features: TFeatures read FFeatures;
    property Workspace: TWorkspace read FWorkspace;
    property MaxLines: Integer read FMaxLines write FMaxLines;
  end;

implementation

uses
  System.IOUtils, System.StrUtils, System.Math, BadgerMemory.Lint, BadgerMemory.Files, BadgerMemory.Imports, BadgerMemory.Diagnose, BadgerMemory.Dfm, BadgerMemory.Refactor, BadgerMemory.Generate, BadgerMemory.Resolver, BadgerMemory.Model, BadgerMemory.Tools, System.RegularExpressions,
  BadgerMemory.Knowledge;

const
  MaxTargets = 5;

constructor TSession.Create(const ARoot, ADatabase: string; AFpc: Boolean; const APlatform, AConfig, AProject: string);
begin
  inherited Create;
  FRoot := ExcludeTrailingPathDelimiter(TPath.GetFullPath(ARoot));
  FDatabase := ADatabase;
  FMaxLines := 200;
  FWorkspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(FRoot, AFpc, APlatform, AConfig, AProject));
  FFeatures := TFeatures.Create(FWorkspace);
end;

destructor TSession.Destroy;
begin
  FStore.Free;
  FFeatures.Free;
  FWorkspace.Free;
  inherited;
end;

function TSession.GetStore: TStore;
begin
  if FStore = nil then
    FStore := TStore.Create(FWorkspace, FRoot, FDatabase);
  Result := FStore;
end;

function TSession.ExistingStore: TStore;
begin
  if (FStore <> nil) or (FDatabase <> '') or TFile.Exists(TPath.Combine(FRoot, '.badger\index.db')) then
    Result := Store
  else
    Result := nil;
end;

function TSession.Relative(const AFile: string): string;
begin
  if AFile.StartsWith(FRoot + '\', True) then
    Result := AFile.Substring(Length(FRoot) + 1)
  else
    Result := AFile;
end;

function TSession.Settings(out AText: string): Boolean;
var
  Output: TStringBuilder;
  Values: TWorkspaceSettings;

  procedure List(const ATitle: string; const AItems: TArray<string>);
  var
    Item: string;
  begin
    if AItems = nil then
      Exit;
    Output.AppendFormat('%s (%d)', [ATitle, Length(AItems)]).Append(#10);
    for Item in AItems do
      Output.Append('  ').Append(Relative(Item)).Append(#10);
  end;

begin
  Values := FWorkspace.Settings;
  Output := TStringBuilder.Create;
  try
    Output.AppendFormat('platform %s, configuration %s, %s', [Values.Platform, Values.Config,
      IfThen(Values.Fpc, 'FreePascal', 'Delphi')]).Append(#10);
    List('project files', Values.Projects);
    List('defines', Values.Defines);
    List('scope names', Values.Namespaces);
    List('unit aliases', Values.Aliases);
    List('project search paths', Values.SearchPaths);
    List('IDE library path', Values.IdePaths);
    List('IDE browsing path', Values.BrowsingPaths);
    List('library sources', Values.Libraries);
    Output.Append('decompiler for units without source: ').Append(IfThen(Values.DcuTool = '', 'none',
      Values.DcuTool)).Append(#10);
    AText := Output.ToString;
  finally
    Output.Free;
  end;
  Result := True;
end;

function TSession.FullPath(const AFile: string): string;
begin
  if TPath.IsPathRooted(AFile) then
    Exit(TPath.GetFullPath(AFile));
  Result := TPath.GetFullPath(TPath.Combine(FRoot, AFile));
  // A path as typed in the current folder.
  if not TFile.Exists(Result) and TFile.Exists(AFile) then
    Result := TPath.GetFullPath(AFile);
end;

function TSession.Place(const ALocation: TLocation): string;
begin
  Result := Format('%s:%d', [Relative(ALocation.FileName), ALocation.Line]);
end;

function TSession.LineOf(const AFile: string; ALine: Integer): string;
var
  Lines: TStringList;
begin
  Result := '';
  Lines := TStringList.Create;
  try
    Lines.Text := FWorkspace.TextOf(AFile);
    if (ALine >= 1) and (ALine <= Lines.Count) then
      Result := Lines[ALine - 1].Trim;
  finally
    Lines.Free;
  end;
end;

procedure TSession.AddSource(AOut: TStringBuilder; const ALocation: TLocation);
var
  Lines: TStringList;
  I, First, Last, Stop: Integer;
begin
  Lines := TStringList.Create;
  try
    Lines.Text := FWorkspace.TextOf(ALocation.FileName);
    First := ALocation.Line;
    Last := ALocation.EndLine;
    if Last < First then
      Last := First;
    if Last > Lines.Count then
      Last := Lines.Count;
    Stop := Last;
    if Stop - First + 1 > FMaxLines then
      Stop := First + FMaxLines - 1;
    for I := First to Stop do
      if I >= 1 then
        AOut.AppendLine(Format('%6d  %s', [I, Lines[I - 1]]));
    if Stop < Last then
      AOut.AppendLine(Format('        ... %d more lines', [Last - Stop]));
  finally
    Lines.Free;
  end;
end;

function TSession.Targets(const AName: string): TArray<TSymbolInfo>;
begin
  // Looking up nothing must not reach the index.
  if Trim(AName) = '' then
    Exit(nil);
  Result := FFeatures.Lookup(AName);
end;

function TSession.Index(out AText: string): Boolean;
var
  State: TUpdate;
  Failed: string;
begin
  State := Store.Update;
  AText := Format('%d files, %d read, %d removed, %d failed'#10,
    [State.Files, State.Changed, State.Removed, Length(State.Failed)]);
  for Failed in State.Failed do
    AText := AText + 'not indexed: ' + Failed + #10;
  Result := True;
end;

function TSession.Context(const AName: string; out AText: string): Boolean;
var
  Output: TStringBuilder;
  Found: TArray<TSymbolInfo>;
  Info, Base: TSymbolInfo;
  I: Integer;
  Outline_: TOutlineItem;
  Note: TNote;
begin
  Output := TStringBuilder.Create;
  try
    Found := Targets(AName);
    Result := Found <> nil;
    for I := 0 to High(Found) do
    begin
      Info := Found[I];
      if I >= MaxTargets then
      begin
        Output.AppendLine(Format('also: %s  %s', [Info.Qualified, Place(Info.Declaration)]));
        Continue;
      end;
      Output.AppendLine(Format('## %s %s', [Info.Kind, Info.Qualified]));
      Output.AppendLine(Format('%s  (unit %s)', [Place(Info.Declaration), Info.UnitName]));
      Output.AppendLine;
      if Info.Kind = 'unit' then
      begin
        for Outline_ in FFeatures.Outline(Info.Declaration.FileName) do
          if Outline_.Depth = 0 then
            Output.AppendLine(Format('%6d  %-10s %s', [Outline_.Info.Declaration.Line, Outline_.Info.Kind,
              Outline_.Info.Signature]));
      end
      else
      begin
        AddSource(Output, Info.Declaration);
        if Info.IsType then
        begin
          for Base in FFeatures.Supertypes(Info) do
            Output.AppendLine(Format('base: %s  %s', [Base.Qualified, Place(Base.Declaration)]));
          var Listed := False;
          for Outline_ in FFeatures.Outline(Info.Declaration.FileName) do
            if Outline_.Info.IsRoutine and (Outline_.Info.Implementation_.FileName <> '') and
              Outline_.Info.Qualified.StartsWith(Info.Qualified + '.', True) then
            begin
              if not Listed then
                Output.AppendLine.AppendLine('Implementations:');
              Listed := True;
              Output.AppendLine(Format('%6d-%-6d %s', [Outline_.Info.Implementation_.Line,
                Outline_.Info.Implementation_.EndLine, Outline_.Info.Qualified]));
            end;
        end
        else if Info.Implementation_.FileName <> '' then
        begin
          Output.AppendLine;
          Output.AppendLine('Implementation, ' + Place(Info.Implementation_) + ':');
          AddSource(Output, Info.Implementation_);
        end;
      end;
      Output.AppendLine;
    end;
    if Result and TFile.Exists(TPath.Combine(FRoot, '.badger\index.db')) then
      for Note in Store.Notes(AName, '') do
        Output.AppendLine(Format('%s #%d (%s): %s %s', [Note.Kind, Note.Id, Note.Created, Note.Text,
          IfThen(Note.Stale <> '', '[stale: ' + Note.Stale + ']', '')]));
    AText := Output.ToString;
  finally
    Output.Free;
  end;
end;

function TSession.Find(const AText_: string; ALimit: Integer; out AText: string): Boolean;
var
  Output: TStringBuilder;
  Item: TFound;
begin
  Store.Update;
  Output := TStringBuilder.Create;
  try
    Result := False;
    for Item in Store.Find(AText_, ALimit) do
    begin
      Result := True;
      Output.AppendLine(Format('%-10s %s  %s:%d', [Item.Kind, Item.Qualified, Store.Relative(Item.FileName), Item.Line]));
    end;
    AText := Output.ToString;
  finally
    Output.Free;
  end;
end;

// What an entry of a method family is to the named method, which is entry 0.
function Relation(AIndex: Integer; ABaseFirst: Boolean): string;
begin
  if AIndex = 0 then
    Result := ''
  else if (AIndex = 1) and ABaseFirst then
    Result := 'overridden '
  else
    Result := 'override ';
end;

function TSession.References(const AName: string; out AText: string): Boolean;
var
  Output: TStringBuilder;
  Info: TSymbolInfo;
  Item: TReference;
  I: Integer;
  Items: TArray<TReference>;
begin
  Output := TStringBuilder.Create;
  try
    Result := False;
    I := 0;
    for Info in Targets(AName) do
    begin
      if I >= MaxTargets then
        Break;
      Inc(I);
      Result := True;
      var BaseFirst: Boolean;
      var Outside: string;
      var Related := FFeatures.Family(Info, BaseFirst, Outside);
      var All := [Info] + Related;
      for var K := 0 to High(All) do
      begin
        Items := FFeatures.ReferencesOfSymbol(All[K]);
        Output.AppendLine(Format('## %s%s %s: %d places  (%s)', [Relation(K, BaseFirst), All[K].Kind,
          All[K].Qualified, Length(Items), Place(All[K].Declaration)]));
        for Item in Items do
          Output.AppendLine(Format('%s:%d  %s%s', [Relative(Item.Location.FileName), Item.Location.Line,
            LineOf(Item.Location.FileName, Item.Location.Line), IfThen(Item.IsDeclaration, '   (declaration)',
            IfThen(Item.IsWrite, '   (write)', ''))]));
      end;
      if Outside <> '' then
        Output.AppendLine('overrides ' + Outside + ', declared outside of the project');
    end;
    AText := Output.ToString;
  finally
    Output.Free;
  end;
end;

function TSession.Callers(const AName: string; out AText: string): Boolean;
var
  Output: TStringBuilder;
  Info: TSymbolInfo;
  Item: TReference;
  I: Integer;
begin
  Output := TStringBuilder.Create;
  try
    Result := False;
    I := 0;
    for Info in Targets(AName) do
    begin
      if I >= MaxTargets then
        Break;
      Inc(I);
      Result := True;
      var BaseFirst: Boolean;
      var Outside: string;
      var Related := FFeatures.Family(Info, BaseFirst, Outside);
      var All := [Info] + Related;
      for var K := 0 to High(All) do
      begin
        var Calls := FFeatures.Callers(All[K]);
        if (K > 0) and (Calls = nil) then
          Continue;
        Output.AppendLine(Format('## callers of %s%s  (%s)', [Relation(K, BaseFirst), All[K].Qualified,
          Place(All[K].Declaration)]));
        for Item in Calls do
          Output.AppendLine(Format('  %-40s %s:%d  %s', [Item.Container, Relative(Item.Location.FileName),
            Item.Location.Line, LineOf(Item.Location.FileName, Item.Location.Line)]));
      end;
    end;
    AText := Output.ToString;
  finally
    Output.Free;
  end;
end;

function TSession.Callees(const AName: string; out AText: string): Boolean;
var
  Output: TStringBuilder;
  Info: TSymbolInfo;
  Item: TReference;
begin
  Output := TStringBuilder.Create;
  try
    Result := False;
    for Info in Targets(AName) do
    begin
      if not Info.IsRoutine then
        Continue;
      Result := True;
      Output.AppendLine(Format('## %s calls  (%s)', [Info.Qualified, Place(Info.Declaration)]));
      for Item in FFeatures.Callees(Info) do
        Output.AppendLine(Format('  %-48s %s', [Item.Container, Place(Item.ContainerLocation)]));
    end;
    AText := Output.ToString;
  finally
    Output.Free;
  end;
end;

// What is affected by a change: the routines that use the name, those that use these, and derived types.
function TSession.Impact(const AName: string; ADepth: Integer; out AText: string): Boolean;
const
  MaxEntries = 200;
var
  Output: TStringBuilder;
  Seen: TDictionary<string, Boolean>;
  Files: TDictionary<string, Boolean>;
  Count: Integer;

  procedure Walk(const AInfo: TSymbolInfo; ALevel: Integer);
  var
    Item: TReference;
    Next: TSymbolInfo;
    Key: string;
  begin
    for Item in FFeatures.ReferencesOfSymbol(AInfo) do
    begin
      if Item.IsDeclaration or (Count >= MaxEntries) then
        Continue;
      Files.AddOrSetValue(LowerCase(Item.Location.FileName), True);
      Key := LowerCase(Item.Container + '|' + Item.ContainerLocation.FileName);
      if Seen.ContainsKey(Key) then
        Continue;
      Seen.Add(Key, True);
      Inc(Count);
      Output.AppendLine(Format('%s%s  %s:%d', [StringOfChar(' ', ALevel * 2), Item.Container,
        Relative(Item.Location.FileName), Item.Location.Line]));
      if (ALevel < ADepth) and (Item.ContainerLocation.Line > 1) and
        FFeatures.SymbolAt(Item.ContainerLocation.FileName, Item.ContainerLocation.Line, Item.ContainerLocation.Col,
        Next) and Next.IsRoutine then
        Walk(Next, ALevel + 1);
    end;
  end;

var
  Info, Derived: TSymbolInfo;
begin
  Output := TStringBuilder.Create;
  Seen := TDictionary<string, Boolean>.Create;
  Files := TDictionary<string, Boolean>.Create;
  try
    Result := False;
    for Info in Targets(AName) do
    begin
      Result := True;
      Count := 0;
      Seen.Clear;
      Output.AppendLine(Format('## impact of %s %s  (%s)', [Info.Kind, Info.Qualified, Place(Info.Declaration)]));
      if Info.IsType then
        for Derived in FFeatures.Subtypes(Info) do
          Output.AppendLine(Format('derived: %s  %s', [Derived.Qualified, Place(Derived.Declaration)]));
      var BaseFirst: Boolean;
      var Outside: string;
      var Related := FFeatures.Family(Info, BaseFirst, Outside);
      for var K := 0 to High(Related) do
      begin
        Output.AppendLine(Format('same signature: %s%s  %s', [Relation(K + 1, BaseFirst), Related[K].Qualified,
          Place(Related[K].Declaration)]));
        Files.AddOrSetValue(LowerCase(Related[K].Declaration.FileName), True);
      end;
      if Outside <> '' then
        Output.AppendLine('same signature: ' + Outside + ', declared outside of the project');
      Walk(Info, 1);
      for var Other in Related do
        Walk(Other, 1);
      Output.AppendLine(Format('%d routines or units affected in %d files%s', [Count, Files.Count,
        IfThen(Count >= MaxEntries, ' (list cut off)', '')]));
      Break;
    end;
    AText := Output.ToString;
  finally
    Files.Free;
    Seen.Free;
    Output.Free;
  end;
end;

function TSession.Hierarchy(const AName: string; out AText: string): Boolean;
var
  Output: TStringBuilder;
  Info, Item: TSymbolInfo;
begin
  Output := TStringBuilder.Create;
  try
    Result := False;
    for Info in Targets(AName) do
    begin
      if not Info.IsType then
        Continue;
      Result := True;
      Output.AppendLine(Format('## %s %s  (%s)', [Info.Kind, Info.Qualified, Place(Info.Declaration)]));
      Output.AppendLine('ancestors:');
      for Item in FFeatures.Supertypes(Info) do
        Output.AppendLine(Format('  %-40s %s', [Item.Qualified, Place(Item.Declaration)]));
      Output.AppendLine('descendants:');
      for Item in FFeatures.Subtypes(Info) do
        Output.AppendLine(Format('  %-40s %s', [Item.Qualified, Place(Item.Declaration)]));
    end;
    AText := Output.ToString;
  finally
    Output.Free;
  end;
end;

function TSession.Dependencies(const AUnit: string; out AText: string): Boolean;
var
  Used, Users: TArray<string>;
  Item: string;
begin
  Store.Update;
  Result := Store.Dependencies(AUnit, Used, Users);
  if not Result then
    Exit;
  AText := 'uses (* = part of the project):'#10;
  for Item in Used do
    AText := AText + '  ' + Item + #10;
  AText := AText + 'used by:'#10;
  for Item in Users do
    AText := AText + '  ' + Item + #10;
end;

function TSession.Outline(const AFile: string; out AText: string): Boolean;
var
  Output: TStringBuilder;
  Item: TOutlineItem;
  Path: string;
begin
  Path := FullPath(AFile);
  if not TFile.Exists(Path) then
  begin
    Path := FWorkspace.FileOfUnit(AFile);
    if Path = '' then
      Exit(False);
  end;
  Output := TStringBuilder.Create;
  try
    Output.AppendLine(Relative(Path));
    for Item in FFeatures.Outline(Path) do
    begin
      // The heading of a routine or property names its kind itself.
      var Text := Item.Info.Signature;
      if not Item.Info.IsRoutine and (Item.Info.Kind <> 'property') then
        Text := Item.Info.Kind + ' ' + Text;
      Output.AppendLine(Format('%6d  %s%s', [Item.Info.Declaration.Line, StringOfChar(' ', Item.Depth * 2), Text]));
    end;
    AText := Output.ToString;
    Result := True;
  finally
    Output.Free;
  end;
end;

function TSession.Lint(const APath: string; out AText: string): Boolean;
var
  Output: TStringBuilder;
  Files: TArray<string>;
  Path, Target: string;
  Finding: TFinding;
  Count: array[TSeverity] of Integer;
  Severity: TSeverity;
begin
  if APath = '' then
    Files := FWorkspace.RootFiles
  else
  begin
    Target := FullPath(APath);
    if TDirectory.Exists(Target) then
      Files := SourceFiles(Target, False)
    else if TFile.Exists(Target) then
      Files := [Target]
    else
      Exit(False);
  end;
  Output := TStringBuilder.Create;
  try
    for Severity := Low(TSeverity) to High(TSeverity) do
      Count[Severity] := 0;
    for Path in Files do
    begin
      for Finding in LintFile(FWorkspace, Path) do
      begin
        Inc(Count[Finding.Severity]);
        Output.AppendLine(Format('%s(%d,%d): %s %s: %s', [Relative(Finding.FileName), Finding.Line, Finding.Col,
          SeverityNames[Finding.Severity], Finding.Rule, Finding.Message]));
      end;
      FWorkspace.Collect;
    end;
    Output.AppendLine(Format('%d files: %d errors, %d warnings, %d hints', [Length(Files), Count[svError],
      Count[svWarning], Count[svInfo]]));
    AText := Output.ToString;
    Result := True;
  finally
    Output.Free;
  end;
end;

function TSession.Errors(const APath: string; out AText: string): Boolean;
var
  Files: TArray<string>;
  Output: TStringBuilder;
  Count: Integer;
begin
  var Path := FullPath(APath);
  if APath = '' then
    Files := FWorkspace.RootFiles
  else if TFile.Exists(Path) then
    Files := [Path]
  else if TDirectory.Exists(Path) then
    Files := SourceFiles(Path, False)
  else
    Exit(False);
  Output := TStringBuilder.Create;
  try
    Count := 0;
    var Unchecked := 0;
    for var Item in Files do
    begin
      // Silence about a file that was skipped must not read as "no errors".
      var Missing := '';
      if not IsFormFile(Item) then
        Missing := UnknownUnit(FWorkspace, Item);
      if Missing <> '' then
      begin
        Inc(Unchecked);
        if Unchecked <= 10 then
          Output.AppendLine(Format('%s: not checked, unit ''%s'' was not found', [Item, Missing]));
      end;
      if not IsFormFile(Item) then
        for var Finding in LintFile(FWorkspace, Item, False) do
          if (Finding.Severity = svError) and (MatchText(Finding.Rule,
            ['syntax', 'declaration-mismatch', 'implemented-twice', 'undeclared-method', 'missing-implementation',
            'declared-twice', 'overload-missing', 'unit-uses-itself', 'outside-loop', 'exit-value', 'loop-variable-assigned',
            'constant-assigned', 'duplicate-case-label'])) then
          begin
            Inc(Count);
            if Count <= Max(200, FMaxLines) then
              Output.AppendLine(Format('%s(%d,%d): %s [%s]', [Item, Finding.Line, Finding.Col, Finding.Message,
                Finding.Rule]));
          end;
      for var Problem in Diagnose(FWorkspace, Item) do
      begin
        Inc(Count);
        if Count <= Max(200, FMaxLines) then
          Output.AppendLine(Format('%s(%d,%d): %s [%s]', [Item, Problem.Line, Problem.Col, Problem.Message,
            Problem.Rule]));
      end;
    end;
    Output.AppendLine(Format('%d files, %d errors%s', [Length(Files), Count,
      IfThen(Unchecked > 0, Format(', %d not checked', [Unchecked]), '')]));
    AText := Output.ToString;
    Result := True;
  finally
    Output.Free;
  end;
end;

function TSession.Signature(const AName, AParameters: string; AValues: TStrings; AApply: Boolean;
  out AText: string): Boolean;
begin
  var Found := Targets(AName);
  if Found = nil then
    Exit(False);
  Result := True;
  if Length(Found) > 1 then
  begin
    AText := Format('%d declarations are named %s; give the qualified name of one'#10, [Length(Found), AName]);
    for var Info in Found do
      AText := AText + Info.Qualified + '  ' + Place(Info.Declaration) + #10;
    Exit;
  end;
  try
    var Changes := ChangeSignature(FWorkspace, FFeatures, Found[0], AParameters, AValues);
    AText := Preview(Changes);
    if AApply then
    begin
      ApplyChanges(Changes);
      AText := AText + Format('%d changes written; compile to verify'#10, [Length(Changes)]);
    end
    else
      AText := AText + Format('%d changes, nothing written yet'#10, [Length(Changes)]);
  except
    on E: EArgumentException do
      AText := 'refused: ' + E.Message + #10;
  end;
end;

function TSession.Unused(const AFile: string; AApply: Boolean; out AText: string): Boolean;
var
  Units: TArray<string>;
begin
  var Path := FullPath(AFile);
  if not TFile.Exists(Path) then
    Exit(False);
  Result := True;
  try
    var Changes := UnusedUnits(FWorkspace, Path, Units);
    if Units = nil then
    begin
      AText := 'every unit is used'#10;
      Exit;
    end;
    AText := 'no name is taken from: ' + string.Join(', ', Units) + #10;
    if AApply then
    begin
      ApplyChanges(Changes);
      AText := AText + 'removed; compile to verify'#10;
    end;
  except
    on E: EArgumentException do
      AText := 'refused: ' + E.Message + #10;
  end;
end;

// "12" or "12-18".
procedure LineRange(const AText: string; out AFirst, ALast: Integer);
begin
  var Parts := AText.Split(['-']);
  if (Parts = nil) or not TryStrToInt(Parts[0], AFirst) then
    raise EArgumentException.Create('a line or a range of lines is expected: ' + AText);
  ALast := AFirst;
  if (Length(Parts) > 1) and not TryStrToInt(Parts[1], ALast) then
    raise EArgumentException.Create('a line or a range of lines is expected: ' + AText);
end;

// AName is a type, a routine, a variable or lines; AText a declaration, code or a new name; AOption a type or section.
function TSession.Generate(const AAction, AFile, AName, AText, AOption: string; AApply: Boolean;
  out AResult: string): Boolean;
var
  Changes: TArray<TChange>;
  Names: TArray<string>;
  First, Last: Integer;
begin
  var Path := FullPath(AFile);
  if not TFile.Exists(Path) then
    Exit(False);
  Result := True;
  Names := nil;
  try
    if AAction = 'complete' then
      Changes := CompleteCode(FWorkspace, Path, AName, Names)
    else if AAction = 'add' then
      Changes := AddMember(FWorkspace, Path, AName, AText, AOption, '')
    else if AAction = 'replace' then
      Changes := ReplaceRoutine(FWorkspace, Path, AName, AText)
    else if AAction = 'declare' then
    begin
      LineRange(AText, First, Last);
      Changes := DeclareVariable(FWorkspace, Path, AName, AOption, First);
    end
    else if AAction = 'extract' then
    begin
      LineRange(AName, First, Last);
      Changes := ExtractMethod(FWorkspace, Path, First, Last, AText);
    end
    else if AAction = 'empty' then
      Changes := RemoveEmptyMethods(FWorkspace, FFeatures, Path, Names)
    else if AAction = 'forward' then
      Changes := AddForwards(FWorkspace, Path, Names)
    else
      Exit(False);
    AResult := '';
    if Names <> nil then
      AResult := string.Join(', ', Names) + #10;
    if Changes = nil then
      AResult := 'nothing to do'#10
    else if AApply then
    begin
      ApplyChanges(Changes);
      AResult := AResult + 'written; compile to verify'#10;
    end
    else
    begin
      for var Item in Changes do
        AResult := AResult + Format('--- %s(%d-%d)'#10'%s'#10, [ExtractFileName(Item.FileName), Item.Line,
          Item.EndLine, Item.NewText.TrimRight]);
      AResult := AResult + 'nothing written yet'#10;
    end;
  except
    on E: EArgumentException do
      AResult := 'refused: ' + E.Message + #10;
  end;
end;

function TSession.Api(const AName: string; out AText: string): Boolean;
var
  Resolver: TResolver;
  Output: TStringBuilder;
  Seen: TDictionary<string, Boolean>;
begin
  var Found := Targets(AName);
  var Declared: TSymbol := nil;
  for var Info in Found do
    if Declared = nil then
    begin
      var Model := FWorkspace.ModelOfFile(Info.Declaration.FileName);
      if Model <> nil then
        for var Symbol in Model.Symbols do
          if (Symbol.Kind in [skClass, skRecord, skInterface, skObject, skHelper]) and
            (Symbol.Line = Info.Declaration.Line) and SameText(Symbol.Name, Info.Name) then
            Declared := Symbol;
    end;
  if Declared = nil then
    Exit(False);
  Resolver := TResolver.Create(FWorkspace);
  Output := TStringBuilder.Create;
  Seen := TDictionary<string, Boolean>.Create;
  try
    // Ancestors of the libraries have hundreds of members; they are named and can be asked for.
    var Library_: TArray<string> := nil;
    for var Part in [Declared] + Resolver.Ancestors(Declared) do
    begin
      if MatchText(Part.Name, ['TObject', 'IInterface', 'IUnknown']) or (Part.Members = nil) then
        Continue;
      if (Part <> Declared) and not Part.Owner.FileName.StartsWith(FRoot, True) then
      begin
        Library_ := Library_ + [Format('%s (%s)', [Part.Name, Part.Owner.Name])];
        Continue;
      end;
      Output.AppendLine(Format('## %s  (%s, line %d)', [Part.Name, Part.Owner.Name, Part.Line]));
      var Own: TArray<string> := nil;
      for var Member in Part.Members do
      begin
        // An override or a redeclaration was listed with the descendant.
        if (Member.Visibility in [visPrivate, visStrictPrivate]) or (Member.Kind = skTypeParam) or
          Seen.ContainsKey(LowerCase(Member.Name)) then
          Continue;
        var Line := Member.Signature;
        if Line = '' then
          Line := Member.Name;
        if Member.Visibility in [visProtected, visStrictProtected] then
          Line := 'protected ' + Line;
        Output.AppendLine('  ' + Line);
        Own := Own + [LowerCase(Member.Name)];
      end;
      for var Name in Own do
        Seen.AddOrSetValue(Name, True);
    end;
    if Library_ <> nil then
      Output.AppendLine('further ancestors, not listed: ' + string.Join(', ', Library_));
    AText := Output.ToString;
    Result := True;
  finally
    Seen.Free;
    Output.Free;
    Resolver.Free;
  end;
end;

function TSession.Changed(out AText: string): Boolean;
var
  Output: TStringBuilder;
  Files, Names: TArray<string>;
  Count: Integer;
begin
  Result := True;
  Output := TStringBuilder.Create;
  try
    try
      Files := ChangedSources(FRoot);
    except
      on E: EArgumentException do
      begin
        AText := E.Message + #10;
        Exit;
      end;
    end;
    Names := nil;
    for var Path in Files do
      if MatchText(ExtractFileExt(Path), ['.pas', '.pp']) then
        Names := Names + [ChangeFileExt(ExtractFileName(Path), '')];
    Count := 0;
    for var Path in Files do
      for var Finding in LintFile(FWorkspace, Path) do
      begin
        Inc(Count);
        Output.AppendLine(Format('%s(%d,%d): %s %s [%s]', [Finding.FileName, Finding.Line, Finding.Col,
          SeverityNames[Finding.Severity], Finding.Message, Finding.Rule]));
      end;
    // A changed interface breaks the units that use it, not the changed one.
    var Users := 0;
    if Names <> nil then
      for var Path in FWorkspace.RootFiles do
      begin
        var Model := FWorkspace.ModelOfFile(Path);
        if (Model = nil) or MatchText(Path, Files) then
          Continue;
        var Uses_ := False;
        for var Name in Model.UsesInterface + Model.UsesImplementation do
          Uses_ := Uses_ or MatchText(Name, Names);
        if not Uses_ then
          Continue;
        Inc(Users);
        for var Problem in Diagnose(FWorkspace, Path) do
        begin
          Inc(Count);
          Output.AppendLine(Format('%s(%d,%d): error %s [%s]', [Path, Problem.Line, Problem.Col, Problem.Message,
            Problem.Rule]));
        end;
      end;
    if (ExistingStore <> nil) or (GlobalRules <> nil) then
    begin
      var Rules := TRuleCheck.Create(ExistingStore, FRoot);
      try
        for var Violation in Rules.ProtectedChanges do
        begin
          Inc(Count);
          Output.AppendLine(Describe(nil, Violation));
        end;
        // Only what the changes brought in.
        for var Path in Files do
          for var Violation in Rules.Check(Path, True) do
          begin
            Inc(Count);
            Output.AppendLine(Describe(nil, Violation));
          end;
      finally
        Rules.Free;
      end;
    end;
    Output.AppendLine(Format('%d changed files, %d units that use them, %d findings', [Length(Files), Users, Count]));
    AText := Output.ToString;
  finally
    Output.Free;
  end;
end;

// "System.SysUtils" and "SysUtils" name the same unit.
function Unscoped(const AName: string): string;
begin
  Result := AName;
  for var Scope in ['System.', 'Vcl.', 'Winapi.', 'Data.'] do
    if StartsText(Scope, Result) then
      Exit(Result.Substring(Length(Scope)));
end;

function TSession.AddUnit(const AFile, AUnit: string; AImplementation: Boolean; out AText: string): Boolean;
var
  Changes: TArray<TChange>;
begin
  var Path := FullPath(AFile);
  // Naming a unit twice does not compile, also not with and without its scope.
  var Model := FWorkspace.ModelOfFile(Path);
  if Model <> nil then
  begin
    var Wanted := Unscoped(AUnit);
    for var Name in Model.UsesInterface do
      if SameText(Unscoped(Name), Wanted) then
      begin
        AText := Name + ' is already used'#10;
        Exit(True);
      end;
    for var Name in Model.UsesImplementation do
      if SameText(Unscoped(Name), Wanted) then
      begin
        if AImplementation then
          AText := Name + ' is already used'#10
        else
          AText := Name + ' is used in the implementation; move it by hand if the interface needs it'#10;
        Exit(True);
      end;
  end;
  var Imports := TImports.Create(FWorkspace);
  try
    Changes := nil;
    for var Edit in Imports.Edits(Path, AUnit, not AImplementation) do
    begin
      var Change := Default(TChange);
      Change.FileName := Path;
      Change.Line := Edit.Line;
      Change.Col := Edit.Col;
      Change.EndLine := Edit.EndLine;
      Change.EndCol := Edit.EndCol;
      Change.NewText := Edit.NewText;
      Changes := Changes + [Change];
    end;
  finally
    Imports.Free;
  end;
  Result := Changes <> nil;
  if Result then
  begin
    AText := Preview(Changes);
    ApplyChanges(Changes);
  end
  else
    AText := '';
end;

function TSession.Tests(const AName: string; out AText: string): Boolean;
var
  Reached: TDictionary<string, Boolean>;
  Output: TStringBuilder;
  Count: Integer;
begin
  Result := True;
  Reached := TDictionary<string, Boolean>.Create;
  Output := TStringBuilder.Create;
  try
    if AName = '' then
    begin
      for var Path in ChangedSources(FRoot) do
        Reached.AddOrSetValue(LowerCase(ChangeFileExt(ExtractFileName(Path), '')), True);
    end
    else
    begin
      for var Info in Targets(AName) do
        Reached.AddOrSetValue(LowerCase(ChangeFileExt(ExtractFileName(Info.Declaration.FileName), '')), True);
      if Reached.Count = 0 then
        Exit(False);
    end;
    // Everything that uses a reached unit is reached as well.
    var Grown := True;
    while Grown do
    begin
      Grown := False;
      for var Path in FWorkspace.RootFiles do
      begin
        var Model := FWorkspace.ModelOfFile(Path);
        var Name := LowerCase(ChangeFileExt(ExtractFileName(Path), ''));
        if (Model = nil) or Reached.ContainsKey(Name) then
          Continue;
        for var Used in Model.UsesInterface + Model.UsesImplementation do
          if Reached.ContainsKey(LowerCase(Used)) then
          begin
            Reached.AddOrSetValue(Name, True);
            Grown := True;
            Break;
          end;
      end;
    end;
    Count := 0;
    for var Path in FWorkspace.RootFiles do
      if Reached.ContainsKey(LowerCase(ChangeFileExt(ExtractFileName(Path), ''))) then
      begin
        var Source := FWorkspace.TextOf(Path);
        if ContainsText(Source, '[TestFixture') or ContainsText(Source, 'RegisterTestFixture') or
          ContainsText(Source, 'class(TTestCase)') then
        begin
          Inc(Count);
          Output.AppendLine(Relative(Path));
        end;
      end;
    Output.AppendLine(Format('%d units reached, %d with tests', [Reached.Count, Count]));
    AText := Output.ToString;
  finally
    Output.Free;
    Reached.Free;
  end;
end;

function TSession.Build(const AProject, APlatform, AConfig: string; AIde: Integer; out AText: string): Boolean;
var
  Lines: TArray<string>;
  Added, Fixed: Integer;
begin
  var Code := BuildProject(FullPath(AProject), APlatform, AConfig, AIde, Lines);
  Result := Code = 0;
  var Log := string.Join(#10, Lines);
  // Each message is followed by the line it points to, so that the file need not be opened.
  var Folder := ExtractFileDir(FullPath(AProject));
  AText := '';
  for var Line in Lines do
  begin
    AText := AText + Line + #10;
    var Match := TRegEx.Match(Line, '\]\s+([^()\[\]]+\.(?:pas|dpr|dpk|inc))\((\d+)\):');
    if not Match.Success then
      Continue;
    var Source := TPath.Combine(Folder, Match.Groups[1].Value);
    if not TFile.Exists(Source) then
      Source := FWorkspace.FileOfUnit(ChangeFileExt(ExtractFileName(Match.Groups[1].Value), ''));
    if not TFile.Exists(Source) then
      Continue;
    var Number := StrToInt(Match.Groups[2].Value);
    var Text := LineOf(Source, Number).Trim;
    if Text <> '' then
      AText := AText + Format('      %d: %s'#10, [Number, Text]);
  end;
  if Code > 1 then
    Exit;
  // A project that never failed gets no database.
  if Result and not TFile.Exists(TPath.Combine(FRoot, '.badger\index.db')) then
    Exit;
  Store.ImportLog(Log, Added, Fixed);
  if Fixed > 0 then
  begin
    AText := AText + Format('%d earlier errors are gone'#10, [Fixed]);
    // The memory is only worth something if it says what helped.
    var Entries := Store.Errors('', 50);
    // One question for each message that has no solution yet.
    var Known: TArray<string> := nil;
    for var Entry in Entries do
      if Entry.Solution <> '' then
        Known := Known + [Entry.Code + Entry.Message];
    var Asked := 0;
    for var Entry in Entries do
      if (Entry.Fixed <> '') and (Entry.Solution = '') and (Asked < 3) and
        not MatchText(Entry.Code + Entry.Message, Known) then
      begin
        Inc(Asked);
        Known := Known + [Entry.Code + Entry.Message];
        AText := AText + Format('record what solved %s in %s: badger solved %d "<text>"'#10,
          [Entry.Code, Entry.FileName, Entry.Id]);
      end;
  end;
  var Seen: TArray<string> := nil;
  for var Match in TRegEx.Matches(Log, '\b[EF]\d{4}\b') do
    if not MatchText(Match.Value, Seen) then
    begin
      Seen := Seen + [Match.Value];
      for var Entry in Store.Errors(Match.Value, 20) do
        if Entry.Solution <> '' then
        begin
          AText := AText + Format('%s was solved before (#%d): %s'#10, [Match.Value, Entry.Id, Entry.Solution]);
          Break;
        end;
    end;
end;

function TSession.Missing(const AFile: string; out AText: string): Boolean;
var
  Imports: TImports;
  Output: TStringBuilder;
  Seen: TDictionary<string, Boolean>;
begin
  var Path := FullPath(AFile);
  if not TFile.Exists(Path) then
    Exit(False);
  Imports := TImports.Create(FWorkspace);
  Output := TStringBuilder.Create;
  Seen := TDictionary<string, Boolean>.Create;
  try
    for var Item in Imports.Unresolved(Path) do
    begin
      var Key := LowerCase(Item.Name) + BoolToStr(Item.InInterface);
      if Seen.ContainsKey(Key) then
        Continue;
      Seen.Add(Key, True);
      var Units := Imports.UnitsFor(Path, Item);
      if Units <> nil then
        Output.AppendLine(Format('%d:%d  %s  add to the %s uses clause one of: %s', [Item.Line, Item.Col, Item.Name,
          IfThen(Item.InInterface, 'interface', 'implementation'), string.Join(', ', Units)]))
      else if not Item.Member then
        Output.AppendLine(Format('%d:%d  %s  unknown', [Item.Line, Item.Col, Item.Name]));
    end;
    if Output.Length = 0 then
      Output.AppendLine('every name has a declaration');
    AText := Output.ToString;
    Result := True;
  finally
    Seen.Free;
    Output.Free;
    Imports.Free;
  end;
end;

function TSession.At(const APosition: string; out AText: string): Boolean;
var
  Parts: TArray<string>;
  Line, Col, Count: Integer;
  Info: TSymbolInfo;
begin
  Parts := APosition.Split([':']);
  Count := Length(Parts);
  if (Count < 3) or not TryStrToInt(Parts[Count - 2], Line) or not TryStrToInt(Parts[Count - 1], Col) then
    raise EArgumentException.Create('a position is written as file:line:column');
  Result := FFeatures.SymbolAt(FullPath(string.Join(':', Parts, 0, Count - 2)), Line, Col, Info);
  if not Result then
    Exit;
  AText := Format('%s %s'#10'%s'#10'declared: %s'#10, [Info.Kind, Info.Qualified, Info.Signature,
    Place(Info.Declaration)]);
  if Info.Implementation_.FileName <> '' then
    AText := AText + 'implemented: ' + Place(Info.Implementation_) + #10;
  if Info.Documentation <> '' then
    AText := AText + Info.Documentation + #10;
end;

function TSession.Status(out AText: string): Boolean;
begin
  AText := Briefing(ExistingStore, True);
  if AText = '' then
    AText := 'nothing recorded'#10;
  Result := True;
end;

function TSession.Check(const AFile: string; out AText: string): Boolean;
var
  Files: TArray<string>;
begin
  if AFile = '' then
    Files := Workspace.RootFiles
  else
    Files := [FullPath(AFile)];
  if (AFile <> '') and not TFile.Exists(Files[0]) then
    raise EArgumentException.Create('no such file: ' + AFile);
  var Output := TStringBuilder.Create;
  var Rules := TRuleCheck.Create(ExistingStore, FRoot);
  try
    var Count := 0;
    var Found := 0;
    if AFile = '' then
      for var Violation in Rules.ProtectedChanges do
      begin
        Inc(Found);
        Output.Append(Describe(nil, Violation)).Append(#10);
      end;
    for var FileName in Files do
    begin
      if Rules.Ignored(FileName) then
        Continue;
      Inc(Count);
      for var Violation in Rules.Check(FileName, False) do
      begin
        Inc(Found);
        // The rest would only fill the context of an agent.
        if Found <= FMaxLines then
          Output.Append(Describe(nil, Violation)).Append(#10);
      end;
    end;
    if Found > FMaxLines then
      Output.AppendFormat('%d more; --max raises the limit', [Found - FMaxLines]).Append(#10);
    AText := Output.ToString;
    if AText = '' then
      AText := Format('%d files, no rule broken'#10, [Count]);
  finally
    Rules.Free;
    Output.Free;
  end;
  Result := True;
end;

function TSession.Notes(const ATarget, AKind: string; out AText: string): Boolean;
var
  Item: TNote;
begin
  AText := '';
  for Item in Store.Notes(ATarget, AKind) do
    AText := AText + Format('#%d %s %s %s'#10'    %s'#10, [Item.Id, Item.Kind, Item.Created, Item.Target,
      Item.Text]) + IfThen(Item.Stale <> '', '    stale: ' + Item.Stale + #10, '') +
      IfThen(Item.Done <> '', '    done: ' + Item.Done + #10, '') +
      IfThen(Item.Forbid <> '', '    forbidden: ' + Item.Forbid + #10, '') +
      IfThen(Item.Require <> '', '    required: ' + Item.Require + #10, '') +
      IfThen(Item.Files <> '', '    files: ' + Item.Files + #10, '');
  Result := AText <> '';
end;

function TSession.History(const AFilter: string; out AText: string): Boolean;
var
  Item: TErrorEntry;
begin
  AText := '';
  for Item in Store.Errors(AFilter, 30) do
  begin
    AText := AText + Format('#%d %s %s(%d) %s'#10'    %s'#10, [Item.Id, Item.Code, Item.FileName, Item.Line,
      Item.Created, Item.Message]);
    if Item.Solution <> '' then
      AText := AText + '    solution: ' + Item.Solution + #10
    else if Item.Fixed <> '' then
      AText := AText + '    fixed ' + Item.Fixed + ', no solution recorded'#10
    else
      AText := AText + '    open'#10;
  end;
  Result := AText <> '';
end;

end.
