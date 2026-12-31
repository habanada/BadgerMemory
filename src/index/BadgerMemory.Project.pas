{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// The settings of a project as its build sees them: the property groups of a .dproj file are evaluated for one
// configuration and platform as MSBuild does it, with the variables of the IDE; the library paths of the IDE and
// the options of Lazarus projects are read as well.
unit BadgerMemory.Project;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections;

type
  TProjectInfo = record
    Config: string;               // configuration the settings belong to
    Platform: string;             // platform the settings belong to
    Defines: TArray<string>;
    SearchPaths: TArray<string>;  // existing folders in which the compiler looks for units, not their subfolders
    IncludePaths: TArray<string>;
    Namespaces: TArray<string>;
    Aliases: TArray<string>;      // "OldName=NewName"
    Files: TArray<string>;        // units the project lists
    function Variables: string;
  end;

  // Where the installed Delphi keeps its files and what its IDE options add to every project.
  TIdeSettings = record
    Root: string;                      // installation folder, empty if no Delphi is installed
    Version: string;                   // "37.0"
    class function Installed: TIdeSettings; static;
    // $(BDS), $(BDSLIB), ... and the variables defined in the IDE; names are in lower case.
    procedure AddVariables(AVariables: TDictionary<string, string>; const APlatform: string);
    // Existing folders of the library search path and the browsing path for a platform.
    procedure LibraryPaths(const APlatform: string; out ASearch, ABrowsing: TArray<string>);
  end;

// AConfig and APlatform are empty for those the project file has active.
function ReadDelphiProject(const AFile, AConfig, APlatform: string; const AIde: TIdeSettings): TProjectInfo;
// The .lpi or .lpk file of a Lazarus project.
function ReadLazarusProject(const AFile: string): TProjectInfo;

implementation

uses
  System.IOUtils, System.StrUtils, System.Win.Registry, Winapi.Windows, BadgerMemory.Xml;

const
  BdsKey = 'Software\Embarcadero\BDS';

function TProjectInfo.Variables: string;
begin
  Result := Config + '|' + Platform;
end;

procedure AddUnique(var AList: TArray<string>; const AValue: string);
begin
  if (AValue <> '') and (IndexText(AValue, AList) < 0) then
    AList := AList + [AValue];
end;

// $(Name) replaced; a name that is not known becomes empty, as in MSBuild.
function Expand(const AText: string; AVariables: TDictionary<string, string>; ADepth: Integer = 0): string;
var
  Start, Finish: Integer;
  Value: string;
begin
  Result := AText;
  Start := Pos('$(', Result);
  while Start > 0 do
  begin
    Finish := PosEx(')', Result, Start + 2);
    if Finish = 0 then
      Break;
    var Name := LowerCase(Copy(Result, Start + 2, Finish - Start - 2));
    if not AVariables.TryGetValue(Name, Value) then
      Value := GetEnvironmentVariable(Name);
    // Variables of the IDE refer to each other; a value of a property is complete already.
    if (ADepth < 4) and Value.Contains('$(') then
      Value := Expand(Value, AVariables, ADepth + 1);
    Delete(Result, Start, Finish - Start + 1);
    Insert(Value, Result, Start);
    Start := PosEx('$(', Result, Start + Length(Value));
  end;
end;

type
  // The conditions of MSBuild: comparisons of strings, "and", "or", "!", brackets and Exists().
  TCondition = record
  private
    FText: string;
    FPosition: Integer;
    FVariables: TDictionary<string, string>;
    FFolder: string;
    procedure SkipBlanks;
    function Accept(const ASymbol: string): Boolean;
    function Operand: string;
    function Primary: Boolean;
    function Conjunction: Boolean;
    function Disjunction: Boolean;
  public
    class function Holds(const AText, AFolder: string; AVariables: TDictionary<string, string>): Boolean; static;
  end;

class function TCondition.Holds(const AText, AFolder: string; AVariables: TDictionary<string, string>): Boolean;
var
  Condition: TCondition;
begin
  if AText.Trim = '' then
    Exit(True);
  Condition.FText := AText;
  Condition.FPosition := 1;
  Condition.FVariables := AVariables;
  Condition.FFolder := AFolder;
  Result := Condition.Disjunction;
end;

procedure TCondition.SkipBlanks;
begin
  while (FPosition <= Length(FText)) and (FText[FPosition] <= ' ') do
    Inc(FPosition);
end;

function TCondition.Accept(const ASymbol: string): Boolean;
begin
  SkipBlanks;
  Result := SameText(Copy(FText, FPosition, Length(ASymbol)), ASymbol);
  if Result then
    Inc(FPosition, Length(ASymbol));
end;

function TCondition.Operand: string;
var
  Start: Integer;
begin
  SkipBlanks;
  if (FPosition <= Length(FText)) and (FText[FPosition] = '''') then
  begin
    Start := FPosition + 1;
    FPosition := PosEx('''', FText, Start);
    if FPosition = 0 then
      FPosition := Length(FText) + 1;
    Result := Copy(FText, Start, FPosition - Start);
    Inc(FPosition);
  end
  else
  begin
    Start := FPosition;
    while (FPosition <= Length(FText)) and (FText[FPosition] > ' ') and
      not CharInSet(FText[FPosition], ['=', '!', '(', ')']) do
      // The brackets of $(Name) belong to the word.
      if Copy(FText, FPosition, 2) = '$(' then
      begin
        FPosition := PosEx(')', FText, FPosition);
        if FPosition = 0 then
          FPosition := Length(FText);
        Inc(FPosition);
      end
      else
        Inc(FPosition);
    Result := Copy(FText, Start, FPosition - Start);
  end;
  Result := Expand(Result, FVariables);
end;

function TCondition.Primary: Boolean;
var
  Left: string;
begin
  if Accept('!') then
    Exit(not Primary);
  if Accept('(') then
  begin
    Result := Disjunction;
    Accept(')');
    Exit;
  end;
  if Accept('Exists(') then
  begin
    Left := Operand;
    Accept(')');
    try
      Left := TPath.Combine(FFolder, Left);
      Exit(TFile.Exists(Left) or TDirectory.Exists(Left));
    except
      Exit(False);
    end;
  end;
  Left := Operand;
  if Accept('==') then
    Result := SameText(Left, Operand)
  else if Accept('!=') then
    Result := not SameText(Left, Operand)
  else
    Result := SameText(Left, 'true');
end;

function TCondition.Conjunction: Boolean;
begin
  Result := Primary;
  while Accept('and ') or Accept('and(') do
  begin
    if FText[FPosition - 1] = '(' then
      Dec(FPosition);
    Result := Primary and Result;
  end;
end;

function TCondition.Disjunction: Boolean;
begin
  Result := Conjunction;
  while Accept('or ') or Accept('or(') do
  begin
    if FText[FPosition - 1] = '(' then
      Dec(FPosition);
    Result := Conjunction or Result;
  end;
end;

{ TIdeSettings }

class function TIdeSettings.Installed: TIdeSettings;
var
  Registry: TRegistry;
  Versions: TStringList;
  I: Integer;
  Folder: string;
begin
  Result := Default(TIdeSettings);
  Registry := TRegistry.Create(KEY_READ);
  Versions := TStringList.Create;
  try
    Registry.RootKey := HKEY_CURRENT_USER;
    if not Registry.OpenKeyReadOnly(BdsKey) then
      Exit;
    Registry.GetKeyNames(Versions);
    Registry.CloseKey;
    // By number: "9.0" is older than "37.0".
    var Best: Double := 0;
    for I := 0 to Versions.Count - 1 do
      if Registry.OpenKeyReadOnly(BdsKey + '\' + Versions[I]) then
      begin
        Folder := ExcludeTrailingPathDelimiter(Registry.ReadString('RootDir'));
        Registry.CloseKey;
        var Number := StrToFloatDef(Versions[I], 0, TFormatSettings.Invariant);
        if (Number > Best) and (Folder <> '') and TDirectory.Exists(Folder) then
        begin
          Best := Number;
          Result.Root := Folder;
          Result.Version := Versions[I];
        end;
      end;
  finally
    Versions.Free;
    Registry.Free;
  end;
end;

procedure TIdeSettings.AddVariables(AVariables: TDictionary<string, string>; const APlatform: string);
var
  Registry: TRegistry;
  Names: TStringList;
  Name: string;
begin
  AVariables.AddOrSetValue('platform', APlatform);
  if Root = '' then
    Exit;
  AVariables.AddOrSetValue('bds', Root);
  AVariables.AddOrSetValue('bdslib', Root + '\lib');
  AVariables.AddOrSetValue('bdsinclude', Root + '\include');
  AVariables.AddOrSetValue('bdsbin', Root + '\bin');
  AVariables.AddOrSetValue('bdscommondir',
    GetEnvironmentVariable('PUBLIC') + '\Documents\Embarcadero\Studio\' + Version);
  AVariables.AddOrSetValue('bdsuserdir', TPath.GetDocumentsPath + '\Embarcadero\Studio\' + Version);
  Registry := TRegistry.Create(KEY_READ);
  Names := TStringList.Create;
  try
    Registry.RootKey := HKEY_CURRENT_USER;
    if Registry.OpenKeyReadOnly(BdsKey + '\' + Version + '\Environment Variables') then
    begin
      Registry.GetValueNames(Names);
      for Name in Names do
        if not SameText(Name, 'PATH') then
          AVariables.AddOrSetValue(LowerCase(Name), Registry.ReadString(Name));
    end;
  finally
    Names.Free;
    Registry.Free;
  end;
end;

procedure TIdeSettings.LibraryPaths(const APlatform: string; out ASearch, ABrowsing: TArray<string>);
var
  Registry: TRegistry;
  Variables: TDictionary<string, string>;

  function Folders(const AValue: string): TArray<string>;
  var
    Item, Folder: string;
  begin
    Result := nil;
    if not Registry.ValueExists(AValue) then
      Exit;
    for Item in Registry.ReadString(AValue).Split([';']) do
    begin
      Folder := ExcludeTrailingPathDelimiter(Expand(Item.Trim, Variables));
      if (Folder <> '') and TDirectory.Exists(Folder) then
        AddUnique(Result, Folder);
    end;
  end;

begin
  ASearch := nil;
  ABrowsing := nil;
  if Root = '' then
    Exit;
  Registry := TRegistry.Create(KEY_READ);
  Variables := TDictionary<string, string>.Create;
  try
    AddVariables(Variables, APlatform);
    Registry.RootKey := HKEY_CURRENT_USER;
    if Registry.OpenKeyReadOnly(BdsKey + '\' + Version + '\Library\' + APlatform) then
    begin
      ASearch := Folders('Search Path');
      ABrowsing := Folders('Browsing Path');
    end;
  finally
    Variables.Free;
    Registry.Free;
  end;
end;

// The full path of an entry of a path list, empty if it is no existing folder.
function ExistingFolder(const ABase, APath: string): string;
begin
  try
    Result := ExcludeTrailingPathDelimiter(TPath.GetFullPath(TPath.Combine(ABase, APath)));
  except
    Exit('');
  end;
  if not TDirectory.Exists(Result) then
    Result := '';
end;

function ReadElements(const AFile: string): TXmlElement;
begin
  try
    Result := ParseXml(TFile.ReadAllText(AFile));
  except
    Result := nil;
  end;
end;

// Applies the property groups of a project or option set file in the order of the file.
procedure Evaluate(const AFile: string; AVariables: TDictionary<string, string>; var AInfo: TProjectInfo;
  ADepth: Integer);
var
  Root: TXmlElement;
  Folder: string;

  procedure Visit(AParent: TXmlElement);
  var
    Element, Item: TXmlElement;
    Name: string;
  begin
    for Element in AParent.Children do
    begin
      if not TCondition.Holds(Element.Attribute('Condition'), Folder, AVariables) then
        Continue;
      if SameText(Element.Name, 'PropertyGroup') then
      begin
        for Item in Element.Children do
          if TCondition.Holds(Item.Attribute('Condition'), Folder, AVariables) then
            AVariables.AddOrSetValue(LowerCase(Item.Name), Expand(Item.Text.Trim, AVariables));
      end
      else if SameText(Element.Name, 'ItemGroup') then
      begin
        for Item in Element.Children do
          if SameText(Item.Name, 'DCCReference') then
          begin
            Name := Expand(Item.Attribute('Include'), AVariables);
            if SameText(ExtractFileExt(Name), '.pas') then
              try
                AddUnique(AInfo.Files, TPath.GetFullPath(TPath.Combine(Folder, Name)));
              except
                Continue;
              end;
          end;
      end
      else if SameText(Element.Name, 'ImportGroup') then
        Visit(Element)
      else if SameText(Element.Name, 'Import') and (ADepth < 4) then
      begin
        Name := Expand(Element.Attribute('Project'), AVariables);
        if SameText(ExtractFileExt(Name), '.optset') then
          try
            Name := TPath.Combine(Folder, Name);
            if TFile.Exists(Name) then
              Evaluate(Name, AVariables, AInfo, ADepth + 1);
          except
            Continue;
          end;
      end;
    end;
  end;

begin
  Folder := ExtractFilePath(AFile);
  Root := ReadElements(AFile);
  if Root = nil then
    Exit;
  try
    Visit(Root);
  finally
    Root.Free;
  end;
end;

// The value of a property group entry before any condition: what the IDE has active.
function ActiveValue(ARoot: TXmlElement; const AName: string): string;
var
  Group, Item: TXmlElement;
begin
  if ARoot <> nil then
    for Group in ARoot.Children do
      if SameText(Group.Name, 'PropertyGroup') and (Group.Attribute('Condition') = '') then
      begin
        Item := Group.Child(AName);
        if Item <> nil then
          Exit(Item.Text.Trim);
      end;
  Result := '';
end;

function ReadDelphiProject(const AFile, AConfig, APlatform: string; const AIde: TIdeSettings): TProjectInfo;
var
  Variables: TDictionary<string, string>;
  Folder: string;

  function Values(const AName: string): TArray<string>;
  var
    Value, Item: string;
  begin
    Result := nil;
    if Variables.TryGetValue(LowerCase(AName), Value) then
      for Item in Value.Split([';']) do
        AddUnique(Result, Item.Trim);
  end;

  procedure Paths(const AName: string; var AList: TArray<string>);
  var
    Item: string;
  begin
    for Item in Values(AName) do
      AddUnique(AList, ExistingFolder(Folder, Item));
  end;

begin
  Result := Default(TProjectInfo);
  Result.Config := AConfig;
  Result.Platform := APlatform;
  Folder := ExtractFilePath(AFile);
  var Root := ReadElements(AFile);
  try
    if Result.Config = '' then
      Result.Config := ActiveValue(Root, 'Config');
    if Result.Platform = '' then
      Result.Platform := ActiveValue(Root, 'Platform');
  finally
    Root.Free;
  end;
  if Result.Config = '' then
    Result.Config := 'Debug';
  if Result.Platform = '' then
    Result.Platform := 'Win32';
  Variables := TDictionary<string, string>.Create;
  try
    AIde.AddVariables(Variables, Result.Platform);
    Variables.AddOrSetValue('config', Result.Config);
    Variables.AddOrSetValue('msbuildprojectname', ChangeFileExt(ExtractFileName(AFile), ''));
    Variables.AddOrSetValue('msbuildprojectdirectory', ExcludeTrailingPathDelimiter(Folder));
    Evaluate(AFile, Variables, Result, 0);
    for var Item in Values('DCC_Define') do
      AddUnique(Result.Defines, Item);
    Paths('DCC_UnitSearchPath', Result.SearchPaths);
    Paths('DCC_IncludePath', Result.IncludePaths);
    Result.Namespaces := Values('DCC_Namespace');
    Result.Aliases := Values('DCC_UnitAlias');
  finally
    Variables.Free;
  end;
end;

function ReadLazarusProject(const AFile: string): TProjectInfo;
var
  Root, Options: TXmlElement;
  Folder: string;

  procedure Paths(AElement: TXmlElement; const AName: string; var AList: TArray<string>);
  var
    Item: TXmlElement;
    Path: string;
  begin
    if AElement = nil then
      Exit;
    Item := AElement.Child(AName);
    if Item <> nil then
      for Path in Item.Attribute('Value').Split([';']) do
        if (Path.Trim <> '') and not Path.Contains('$(') then
          AddUnique(AList, ExistingFolder(Folder, Path.Trim));
  end;

  procedure Find(AElement: TXmlElement);
  var
    Item: TXmlElement;
    Option: string;
  begin
    if SameText(AElement.Name, 'CompilerOptions') then
    begin
      Options := AElement.Child('SearchPaths');
      Paths(Options, 'OtherUnitFiles', Result.SearchPaths);
      Paths(Options, 'IncludeFiles', Result.IncludePaths);
      Options := AElement.Child('Other');
      if (Options <> nil) and (Options.Child('CustomOptions') <> nil) then
        for Option in Options.Child('CustomOptions').Attribute('Value').Split([' ', #9, #10, #13]) do
          if Option.StartsWith('-d') then
            AddUnique(Result.Defines, Option.Substring(2));
    end;
    for Item in AElement.Children do
      Find(Item);
  end;

begin
  Result := Default(TProjectInfo);
  Folder := ExtractFilePath(AFile);
  Root := ReadElements(AFile);
  if Root = nil then
    Exit;
  try
    Find(Root);
  finally
    Root.Free;
  end;
end;

end.
