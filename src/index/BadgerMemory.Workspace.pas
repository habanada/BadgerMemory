{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// The units a program can see: those of the project, those of its search paths and those of the compiler's
// libraries. Files are parsed when first needed and again when they change.
unit BadgerMemory.Workspace;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections, BadgerMemory.Preprocessor, BadgerMemory.Model;

type
  TWorkspaceSettings = record
    Roots: TArray<string>;       // project folders, searched and indexed
    Libraries: TArray<string>;   // folders of units that are only read on demand, with their subfolders
    SearchPaths: TArray<string>; // unit search paths of the projects, without subfolders
    IdePaths: TArray<string>;    // library search path of the IDE, without subfolders
    BrowsingPaths: TArray<string>; // browsing path of the IDE, without subfolders
    Aliases: TArray<string>;     // "OldName=NewName"
    Projects: TArray<string>;    // project files whose settings are used
    DcuTool: string;             // decompiler for units without source, empty to leave them unknown
    Config: string;              // configuration of the first project
    Platform: string;            // "Win32", "Win64", ...
    IncludePaths: TArray<string>;
    Defines: TArray<string>;
    Namespaces: TArray<string>;  // unit scope names, "System", "Vcl", ...
    Fpc: Boolean;
    Win32: Boolean;
    // Folders and settings of the project files below the root, the library paths of the IDE and the library of the
    // installed compiler. An empty platform or configuration is the one the first project has active; AProject
    // names the only project file to read.
    class function ForFolder(const AFolder: string; AFpc: Boolean = False; const APlatform: string = '';
      const AConfig: string = ''; const AProject: string = ''): TWorkspaceSettings; static;
  end;

  TWorkspace = class
  private
    FSettings: TWorkspaceSettings;
    FRootFiles: TList<string>;
    FByName: TDictionary<string, string>;     // lower case unit name -> file
    FScores: TDictionary<string, Integer>;
    FDcus: TDictionary<string, string>;       // lower case unit name -> .dcu file
    FModels: TObjectDictionary<string, TUnitModel>;
    FTimes: TDictionary<string, TDateTime>;
    FOverlays: TDictionary<string, string>;
    FIncludes: TStringList;
    FRetired: TObjectList<TUnitModel>;
    FScanned: Boolean;
    FGeneration: Integer;
    procedure Scan;
    procedure AddUnitFile(const AFile: string; AScore: Integer);
    procedure AddFolder(const AFolder: string; AScore: Integer);
    procedure AddDcuFolder(const AFolder: string);
    // The .dcu file for a unit name, with or without a scope name.
    function FindDcu(const AKey: string; out AFile: string): Boolean;
    function Score(const AFile: string; ABase: Integer): Integer;
    function IsRootFile(const AFile: string): Boolean;
    function Load(const AFile: string; AKeepTree: Boolean = False): TUnitModel;
    function ProfileFor(const AFile, AText: string): TProfile;
  public
    constructor Create(const ASettings: TWorkspaceSettings);
    destructor Destroy; override;
    // Source files of the project folders.
    function RootFiles: TArray<string>;
    function FileOfUnit(const AName: string): string;
    // Every unit that a uses clause could name.
    function UnitNames: TArray<string>;
    // The files of the units that can be read now: sources and compiled units whose interface is in the cache.
    function SourceUnits: TArray<string>;
    // The model of a file, up to date; nil if the file cannot be read.
    function ModelOfFile(const AFile: string): TUnitModel;
    // As ModelOfFile, with the syntax tree present, also for a library unit.
    function ModelWithTree(const AFile: string): TUnitModel;
    // Parses a text as the content of a file without keeping the result. The caller owns it.
    function ParseText(const AFile, AText: string): TUnitModel;
    // The tokens of a file as the parser sees them; the caller frees the result.
    function TokensOf(const AFile: string): TPreprocessed;
    // A unit as named in a uses clause; nil if it is unknown.
    function ModelOfUnit(const AName: string): TUnitModel;
    function TextOf(const AFile: string): string;
    // An editor buffer replaces the file.
    function HasOverlay(const AFile: string): Boolean;
    // Text of an open editor that replaces the file on disk.
    procedure SetOverlay(const AFile, AText: string);
    procedure RemoveOverlay(const AFile: string);
    // Looks for new and deleted files of the project folders.
    procedure Refresh;
    // A file was created, changed or deleted.
    procedure Invalidate(const AFile: string);
    // Frees models that were replaced. Only between requests, as symbols of them may still be in use.
    procedure Collect;
    property Settings: TWorkspaceSettings read FSettings;
    // Grows with every change of a file; results that were computed earlier are out of date then.
    property Generation: Integer read FGeneration;
  end;

// Folder of the sources of the installed compiler, empty if there is none.
function DelphiSourceFolder: string;
function FpcSourceFolder: string;

implementation

uses
  System.IOUtils, System.StrUtils, System.Generics.Defaults, BadgerMemory.Parser, BadgerMemory.Files,
  BadgerMemory.Project, BadgerMemory.Dcu;

const
  DefaultNamespaces: array[0..13] of string = ('System', 'System.Win', 'Winapi', 'Vcl', 'Vcl.Imaging', 'Data',
    'Data.Win', 'Xml', 'Xml.Win', 'Web', 'Soap', 'FMX', 'Datasnap', 'Vcl.Touch');

function DefaultNamespaceList: TArray<string>;
var
  Name: string;
begin
  Result := nil;
  for Name in DefaultNamespaces do
    Result := Result + [Name];
end;

function DelphiSourceFolder: string;
begin
  Result := TIdeSettings.Installed.Root;
  if Result <> '' then
  begin
    Result := TPath.Combine(Result, 'source');
    if not TDirectory.Exists(Result) then
      Result := '';
  end;
end;

function FpcSourceFolder: string;
var
  Base, Folder: string;
begin
  Result := '';
  for Base in ['C:\lazarus\fpc', 'C:\fpc'] do
    if TDirectory.Exists(Base) then
      for Folder in TDirectory.GetDirectories(Base) do
        if TDirectory.Exists(TPath.Combine(Folder, 'source\rtl')) then
          Result := TPath.Combine(Folder, 'source');
  if (Result = '') and TDirectory.Exists('C:\fpcupdeluxe\fpcsrc\rtl') then
    Result := 'C:\fpcupdeluxe\fpcsrc';
end;

{ TWorkspaceSettings }

// Project files below a folder, those nearest to it first.
function ProjectFiles(const ARoot, APattern: string): TArray<string>;
var
  Item: string;
begin
  Result := nil;
  for Item in TDirectory.GetFiles(ARoot, APattern, TSearchOption.soAllDirectories) do
    if not IsExcluded(Item.Substring(Length(ARoot) + 1)) then
      Result := Result + [Item];
  TArray.Sort<string>(Result, TComparer<string>.Construct(
    function(const ALeft, ARight: string): Integer
    begin
      Result := Length(ALeft.Split([PathDelim])) - Length(ARight.Split([PathDelim]));
      if Result = 0 then
        Result := CompareText(ALeft, ARight);
    end));
end;

procedure Merge(var AList: TArray<string>; const AItems: TArray<string>);
var
  Item: string;
begin
  for Item in AItems do
    if IndexText(Item, AList) < 0 then
      AList := AList + [Item];
end;

procedure Add(var ASettings: TWorkspaceSettings; const AInfo: TProjectInfo);
begin
  Merge(ASettings.Defines, AInfo.Defines);
  Merge(ASettings.SearchPaths, AInfo.SearchPaths);
  // The compiler looks for include files in the unit search path too.
  Merge(ASettings.IncludePaths, AInfo.IncludePaths);
  Merge(ASettings.IncludePaths, AInfo.SearchPaths);
  Merge(ASettings.Namespaces, AInfo.Namespaces);
  Merge(ASettings.Aliases, AInfo.Aliases);
  // Units listed by the project may lie outside of its folder.
  for var Item in AInfo.Files do
    Merge(ASettings.SearchPaths, [ExcludeTrailingPathDelimiter(ExtractFilePath(Item))]);
end;

// The value most projects have, the one found first among equals.
function Prevailing(const AValues: TArray<string>): string;
var
  Value, Other: string;
  Count, Best: Integer;
begin
  Result := '';
  Best := 0;
  for Value in AValues do
  begin
    Count := 0;
    for Other in AValues do
      if SameText(Value, Other) then
        Inc(Count);
    if Count > Best then
    begin
      Best := Count;
      Result := Value;
    end;
  end;
end;

// All projects are read for one platform and configuration: the given ones, else those most projects have active.
procedure ReadProjects(var ASettings: TWorkspaceSettings; const AIde: TIdeSettings);
var
  Infos: TArray<TProjectInfo>;
  Platforms, Configs: TArray<string>;
  I: Integer;
begin
  SetLength(Infos, Length(ASettings.Projects));
  Platforms := nil;
  Configs := nil;
  for I := 0 to High(Infos) do
    if SameText(ExtractFileExt(ASettings.Projects[I]), '.dproj') then
    begin
      Infos[I] := ReadDelphiProject(ASettings.Projects[I], ASettings.Config, ASettings.Platform, AIde);
      Platforms := Platforms + [Infos[I].Platform];
      Configs := Configs + [Infos[I].Config];
    end
    else
      Infos[I] := ReadLazarusProject(ASettings.Projects[I]);
  if ASettings.Platform = '' then
    ASettings.Platform := Prevailing(Platforms);
  if ASettings.Config = '' then
    ASettings.Config := Prevailing(Configs);
  for I := 0 to High(Infos) do
  begin
    if SameText(ExtractFileExt(ASettings.Projects[I]), '.dproj') and
      not (SameText(Infos[I].Platform, ASettings.Platform) and SameText(Infos[I].Config, ASettings.Config)) then
      Infos[I] := ReadDelphiProject(ASettings.Projects[I], ASettings.Config, ASettings.Platform, AIde);
    Add(ASettings, Infos[I]);
  end;
end;

class function TWorkspaceSettings.ForFolder(const AFolder: string; AFpc: Boolean; const APlatform, AConfig,
  AProject: string): TWorkspaceSettings;
var
  Root, Source, Name: string;
  Projects: TArray<string>;
  Ide: TIdeSettings;
  Search, Browsing: TArray<string>;
begin
  Result := Default(TWorkspaceSettings);
  Root := ExcludeTrailingPathDelimiter(TPath.GetFullPath(AFolder));
  Result.Roots := [Root];
  Result.Fpc := AFpc;
  Result.Platform := APlatform;
  Result.Config := AConfig;
  Result.DcuTool := DefaultDcuTool;
  Ide := TIdeSettings.Installed;
  Projects := nil;
  if TDirectory.Exists(Root) then
  begin
    if not Result.Fpc then
      Result.Fpc := (Length(TDirectory.GetFiles(Root, '*.lpi')) > 0) or (Length(TDirectory.GetFiles(Root, '*.lpr')) > 0)
        or (Length(TDirectory.GetFiles(Root, '*.lpk')) > 0);
    if AProject <> '' then
      Projects := [TPath.GetFullPath(TPath.Combine(Root, AProject))]
    else if Result.Fpc then
      Projects := ProjectFiles(Root, '*.lpi') + ProjectFiles(Root, '*.lpk')
    else
      Projects := ProjectFiles(Root, '*.dproj');
    for Name in Projects do
      if TFile.Exists(Name) then
        Result.Projects := Result.Projects + [Name];
    ReadProjects(Result, Ide);
  end;
  if Result.Platform = '' then
    Result.Platform := 'Win64';
  Result.Win32 := SameText(Result.Platform, 'Win32');
  if Result.Fpc then
  begin
    Source := FpcSourceFolder;
    if Source <> '' then
      for Name in ['rtl', 'packages'] do
        Result.Libraries := Result.Libraries + [TPath.Combine(Source, Name)];
    if TDirectory.Exists('C:\lazarus\lcl') then
      Result.Libraries := Result.Libraries + ['C:\lazarus\lcl', 'C:\lazarus\components'];
  end
  else
  begin
    Source := DelphiSourceFolder;
    if Source <> '' then
      Result.Libraries := Result.Libraries + [Source];
    Ide.LibraryPaths(Result.Platform, Search, Browsing);
    Result.IdePaths := Search;
    // The sources of the compiler are read with their subfolders already.
    for Name in Browsing do
      if (Source = '') or not Name.StartsWith(Source, True) then
        Result.BrowsingPaths := Result.BrowsingPaths + [Name];
    Merge(Result.Namespaces, DefaultNamespaceList);
  end;
end;

{ TWorkspace }

constructor TWorkspace.Create(const ASettings: TWorkspaceSettings);
begin
  inherited Create;
  FSettings := ASettings;
  FRootFiles := TList<string>.Create;
  FByName := TDictionary<string, string>.Create;
  FScores := TDictionary<string, Integer>.Create;
  FDcus := TDictionary<string, string>.Create;
  FModels := TObjectDictionary<string, TUnitModel>.Create([doOwnsValues]);
  FTimes := TDictionary<string, TDateTime>.Create;
  FOverlays := TDictionary<string, string>.Create;
  FRetired := TObjectList<TUnitModel>.Create(True);
  FIncludes := TStringList.Create;
  FIncludes.AddStrings(ASettings.IncludePaths);
end;

destructor TWorkspace.Destroy;
begin
  FIncludes.Free;
  FRetired.Free;
  FOverlays.Free;
  FTimes.Free;
  FModels.Free;
  FScores.Free;
  FDcus.Free;
  FByName.Free;
  FRootFiles.Free;
  inherited;
end;

// Among files of the same name the one for the target wins.
function TWorkspace.Score(const AFile: string; ABase: Integer): Integer;
const
  Foreign: array[0..49] of string = ('unix', 'linux', 'darwin', 'bsd', 'freebsd', 'netbsd', 'openbsd', 'android',
    'ios', 'os2', 'emx', 'go32v2', 'msdos', 'netware', 'netwlibc', 'amiga', 'morphos', 'aros', 'atari', 'beos',
    'haiku', 'solaris', 'aix', 'wince', 'win16', 'nds', 'gba', 'wii', 'palmos', 'symbian', 'embedded', 'jvm',
    'aarch64', 'arm', 'powerpc', 'm68k', 'posix', 'osx',
    // Interfaces of other systems and widget sets; their unit names repeat the common ones.
    'univint', 'cocoaint', 'carbon', 'cocoa', 'gtk', 'gtk2', 'gtk3', 'qt', 'qt5', 'qt6', 'fpgui', 'customdrawn');
var
  Part: string;
begin
  Result := ABase;
  for Part in LowerCase(ExtractFilePath(AFile)).Split([PathDelim]) do
    if MatchStr(Part, Foreign) then
      Dec(Result, 100)
    else if (Part = 'win') or (Part = 'win64') or (Part = 'windows') or (Part = 'objpas') or (Part = 'win32') then
      Inc(Result, 10)
    else if (Part = 'examples') or (Part = 'tests') or (Part = 'demo') or (Part = 'demos') then
      Dec(Result, 50);
end;

procedure TWorkspace.AddUnitFile(const AFile: string; AScore: Integer);
var
  Key, Extension: string;
  Old: Integer;
begin
  Extension := LowerCase(ExtractFileExt(AFile));
  if (Extension <> '.pas') and (Extension <> '.pp') then
    Exit;
  Key := LowerCase(ChangeFileExt(ExtractFileName(AFile), ''));
  if not FScores.TryGetValue(Key, Old) or (AScore > Old) then
  begin
    FScores.AddOrSetValue(Key, AScore);
    FByName.AddOrSetValue(Key, AFile);
  end;
end;

// The units directly in a folder, as the compiler searches its paths.
procedure TWorkspace.AddFolder(const AFolder: string; AScore: Integer);
var
  Search: TSearchRec;
begin
  if FindFirst(AFolder + PathDelim + '*.*', faAnyFile and not faDirectory, Search) <> 0 then
    Exit;
  try
    repeat
      AddUnitFile(AFolder + PathDelim + Search.Name, AScore);
    until FindNext(Search) <> 0;
  finally
    System.SysUtils.FindClose(Search);
  end;
end;

// The first folder that holds a unit wins, as for the compiler.
procedure TWorkspace.AddDcuFolder(const AFolder: string);
var
  Search: TSearchRec;
begin
  if FindFirst(AFolder + PathDelim + '*.dcu', faAnyFile and not faDirectory, Search) <> 0 then
    Exit;
  try
    repeat
      FDcus.TryAdd(LowerCase(ChangeFileExt(Search.Name, '')), AFolder + PathDelim + Search.Name);
    until FindNext(Search) <> 0;
  finally
    System.SysUtils.FindClose(Search);
  end;
end;

function TWorkspace.FindDcu(const AKey: string; out AFile: string): Boolean;
var
  Space: string;
begin
  Result := FDcus.TryGetValue(AKey, AFile);
  if not Result then
    for Space in FSettings.Namespaces do
      if FDcus.TryGetValue(LowerCase(Space) + '.' + AKey, AFile) then
        Exit(True);
end;

procedure TWorkspace.Scan;
var
  Root, Folder, Item: string;
begin
  if FScanned then
    Exit;
  FScanned := True;
  for Root in FSettings.Roots do
    if TFile.Exists(Root) then
    begin
      FRootFiles.Add(Root);
      AddUnitFile(Root, 1000);
    end
    else if TDirectory.Exists(Root) then
    begin
      for Item in SourceFiles(Root, False) do
      begin
        FRootFiles.Add(Item);
        AddUnitFile(Item, Score(Item.Substring(Length(Root)), 1000));
      end;
      for Folder in IncludeFolders(Root) do
        FIncludes.Add(Folder);
    end;
  for Root in FSettings.SearchPaths do
    AddFolder(Root, 300);
  for Root in FSettings.IdePaths do
    AddFolder(Root, 200);
  if FSettings.DcuTool <> '' then
  begin
    for Root in FSettings.SearchPaths do
      AddDcuFolder(Root);
    for Root in FSettings.IdePaths do
      AddDcuFolder(Root);
  end;
  for Root in FSettings.BrowsingPaths do
    AddFolder(Root, 100);
  for Root in FSettings.Libraries do
    if TDirectory.Exists(Root) then
    begin
      for Item in SourceFiles(Root, False) do
        // The component library of Lazarus before units of the same name among the FreePascal packages.
        AddUnitFile(Item, Score(Item.Substring(Length(Root)), 5 * Ord(SameText(ExtractFileName(Root), 'lcl'))));
      for Folder in IncludeFolders(Root) do
        FIncludes.Add(Folder);
    end;
end;

function TWorkspace.RootFiles: TArray<string>;
begin
  Scan;
  Result := FRootFiles.ToArray;
end;

function TWorkspace.FileOfUnit(const AName: string): string;
var
  Key, Space: string;
begin
  Scan;
  Key := LowerCase(AName);
  for var Alias in FSettings.Aliases do
    if SameText(Alias.Split(['='])[0], AName) and (Length(Alias.Split(['='])) = 2) then
      Key := LowerCase(Alias.Split(['='])[1]);
  if FByName.TryGetValue(Key, Result) then
    Exit;
  for Space in FSettings.Namespaces do
    if FByName.TryGetValue(LowerCase(Space) + '.' + Key, Result) then
      Exit;
  // A unit without source; its interface is produced when it is first asked for.
  Result := '';
  var Dcu := '';
  if FindDcu(Key, Dcu) then
  begin
    Result := DcuInterface(FSettings.DcuTool, Dcu);
    // Also an empty result is kept, so that a unit that cannot be read is tried once.
    FByName.AddOrSetValue(Key, Result);
  end;
end;

function TWorkspace.SourceUnits: TArray<string>;
begin
  Scan;
  var Files := TList<string>.Create;
  try
    for var Item in FByName.Values do
      if Item <> '' then
        Files.Add(Item);
    for var Pair in FDcus do
      if not FByName.ContainsKey(Pair.Key) then
      begin
        var Cached := DcuInterface(FSettings.DcuTool, Pair.Value, True);
        if Cached <> '' then
          Files.Add(Cached);
      end;
    Result := Files.ToArray;
  finally
    Files.Free;
  end;
end;

function TWorkspace.UnitNames: TArray<string>;
var
  Item: string;
begin
  Scan;
  var Names := TList<string>.Create;
  try
    for Item in FByName.Values do
      if Item <> '' then
        Names.Add(ChangeFileExt(ExtractFileName(Item), ''));
    for var Pair in FDcus do
      if not FByName.ContainsKey(Pair.Key) then
        Names.Add(ChangeFileExt(ExtractFileName(Pair.Value), ''));
    Result := Names.ToArray;
  finally
    Names.Free;
  end;
end;

function TWorkspace.IsRootFile(const AFile: string): Boolean;
var
  Root: string;
begin
  for Root in FSettings.Roots do
    if AFile.StartsWith(Root, True) then
      Exit(True);
  Result := False;
end;

function TWorkspace.HasOverlay(const AFile: string): Boolean;
begin
  Result := FOverlays.ContainsKey(LowerCase(AFile));
end;

function TWorkspace.TextOf(const AFile: string): string;
begin
  if not FOverlays.TryGetValue(LowerCase(AFile), Result) then
    Result := ReadSourceFile(AFile);
end;

function TWorkspace.ProfileFor(const AFile, AText: string): TProfile;
var
  Dialect: TDialect;
  Name: string;
begin
  Scan;
  if FSettings.Fpc then
    Dialect := dlFpc
  else
    Dialect := DetectDialect(AText, AFile);
  Result := TProfile.Create(Dialect, not FSettings.Win32);
  for Name in FSettings.Defines do
    Result.Define(Name);
  Result.IncludePaths.AddStrings(FIncludes);
end;

function TWorkspace.TokensOf(const AFile: string): TPreprocessed;
var
  Text: string;
  Profile: TProfile;
begin
  Text := TextOf(AFile);
  Profile := ProfileFor(AFile, Text);
  try
    Result := Preprocess(Text, AFile, Profile);
  finally
    Profile.Free;
  end;
end;

function TWorkspace.ParseText(const AFile, AText: string): TUnitModel;
var
  Profile: TProfile;
begin
  Profile := ProfileFor(AFile, AText);
  try
    Result := TUnitModel.Create(ParseSource(AText, AFile, Profile), AFile);
  finally
    Profile.Free;
  end;
end;

function TWorkspace.Load(const AFile: string; AKeepTree: Boolean): TUnitModel;
begin
  Result := ParseText(AFile, TextOf(AFile));
  // The trees of library units are not looked at, their symbols are enough.
  if not AKeepTree and not IsRootFile(AFile) and not FOverlays.ContainsKey(LowerCase(AFile)) then
    Result.ReleaseTree;
end;

function TWorkspace.ModelWithTree(const AFile: string): TUnitModel;
var
  Key: string;
begin
  Result := ModelOfFile(AFile);
  if (Result = nil) or (Result.Parsed <> nil) then
    Exit;
  Key := LowerCase(AFile);
  Invalidate(AFile);
  try
    Result := Load(AFile, True);
  except
    on E: Exception do
      Exit(nil);
  end;
  FModels.Add(Key, Result);
  var Time: TDateTime := 0;
  FileAge(AFile, Time);
  FTimes.AddOrSetValue(Key, Time);
end;

function TWorkspace.ModelOfFile(const AFile: string): TUnitModel;
var
  Key: string;
  Time, Known: TDateTime;
begin
  Scan;
  Key := LowerCase(AFile);
  Time := 0;
  if not FOverlays.ContainsKey(Key) then
    if not FileAge(AFile, Time) then
      Exit(nil);
  if FModels.TryGetValue(Key, Result) then
  begin
    if FTimes.TryGetValue(Key, Known) and (Known = Time) then
      Exit;
    Invalidate(AFile);
  end;
  try
    Result := Load(AFile);
  except
    on E: Exception do
      Exit(nil);
  end;
  FModels.Add(Key, Result);
  FTimes.AddOrSetValue(Key, Time);
end;

function TWorkspace.ModelOfUnit(const AName: string): TUnitModel;
var
  Found: string;
begin
  Found := FileOfUnit(AName);
  if Found = '' then
    Result := nil
  else
    Result := ModelOfFile(Found);
end;

procedure TWorkspace.SetOverlay(const AFile, AText: string);
begin
  Scan;
  FOverlays.AddOrSetValue(LowerCase(AFile), AText);
  Invalidate(AFile);
  AddUnitFile(AFile, 2000);
end;

procedure TWorkspace.RemoveOverlay(const AFile: string);
begin
  FOverlays.Remove(LowerCase(AFile));
  Invalidate(AFile);
end;

procedure TWorkspace.Refresh;
var
  Root, Item: string;
begin
  if not FScanned then
    Exit;
  Inc(FGeneration);
  FRootFiles.Clear;
  for Root in FSettings.Roots do
    if TFile.Exists(Root) then
      FRootFiles.Add(Root)
    else if TDirectory.Exists(Root) then
      for Item in SourceFiles(Root, False) do
      begin
        FRootFiles.Add(Item);
        AddUnitFile(Item, Score(Item.Substring(Length(Root)), 1000));
      end;
end;

procedure TWorkspace.Invalidate(const AFile: string);
var
  Key: string;
  Pair: TPair<string, TUnitModel>;
begin
  Key := LowerCase(AFile);
  Inc(FGeneration);
  FTimes.Remove(Key);
  if FModels.ContainsKey(Key) then
  begin
    Pair := FModels.ExtractPair(Key);
    FRetired.Add(Pair.Value);
  end;
  if FScanned and IsRootFile(AFile) and (TFile.Exists(AFile) or FOverlays.ContainsKey(Key)) then
  begin
    if IsSourceFile(AFile, False) and not FRootFiles.Contains(AFile) then
    begin
      FRootFiles.Add(AFile);
      AddUnitFile(AFile, 1000);
    end;
  end
  else if FScanned and not TFile.Exists(AFile) and not FOverlays.ContainsKey(Key) then
    FRootFiles.Remove(AFile);
end;

procedure TWorkspace.Collect;
begin
  FRetired.Clear;
end;

end.
