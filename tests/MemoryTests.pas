// SPDX-FileCopyrightText: 2026 Selahattin Erkoc
// SPDX-License-Identifier: MIT
unit MemoryTests;

interface

uses
  System.SysUtils, DUnitX.TestFramework, BadgerMemory.Ast, BadgerMemory.Parser, BadgerMemory.Preprocessor,
  BadgerMemory.Workspace, BadgerMemory.Features, BadgerMemory.Lint, BadgerMemory.Commands, BadgerMemory.Project,
  BadgerMemory.Xml, BadgerMemory.Dcu, BadgerMemory.Imports, BadgerMemory.Diagnose, BadgerMemory.Refactor, BadgerMemory.Generate, System.StrUtils, System.Generics.Defaults, System.Generics.Collections;

type
  [TestFixture]
  TParserTests = class
  private
    function Parse(const ALines: array of string; AFpc: Boolean): TParseResult;
    procedure Accepts(const ALines: array of string; AFpc: Boolean = False);
  public
    [Test]
    procedure Delphi12MultilineString;
    [Test]
    procedure Delphi13TernaryAndNegatedOperators;
    [Test]
    procedure GenericsAttributesAndAnonymousMethods;
    [Test]
    procedure ConditionalCompilationFollowsTheDefines;
    [Test]
    procedure FreePascalModes;
    [Test]
    procedure FreePascalAliasControlCharactersAndBlocks;
    [Test]
    procedure SubrangeBoundsStopBeforeTheInitialValue;
    [Test]
    procedure ControlCharactersAndSwitchesAreRead;
    [Test]
    procedure AnErrorIsReportedAndParsingGoesOn;
    [Test]
    procedure ExpressionText;
  end;

  // A small project on disk; positions in it are found by their text.
  TProjectTests = class
  private
    FFolder: string;
  protected
    function File_(const AName: string): string;
    procedure Put(const AName: string; const ALines: array of string);
    // Line and column of the first occurrence of a text, AOffset characters into it.
    procedure Place(const AName, AText: string; out ALine, ACol: Integer; AOffset: Integer = 0);
    procedure WriteShapes;
  public
    [Setup]
    procedure Setup; virtual;
    [TearDown]
    procedure TearDown; virtual;
  end;

  [TestFixture]
  TFeatureTests = class(TProjectTests)
  private
    FWorkspace: TWorkspace;
    FFeatures: TFeatures;
    function At(const AName, AText: string; AOffset: Integer = 0): TSymbolInfo;
  public
    [Setup]
    procedure Setup; override;
    [TearDown]
    procedure TearDown; override;
    [Test]
    procedure DefinitionAcrossUnits;
    [Test]
    procedure InferredAndLoopVariables;
    [Test]
    procedure OverloadsAreToldApartByArguments;
    [Test]
    procedure HelpersGenericsAndWith;
    [Test]
    procedure ReferencesIgnoreSameNames;
    [Test]
    procedure ImplementationsOfAVirtualMethod;
    [Test]
    procedure TypeOfAVariable;
    [Test]
    procedure TheFirstMemberOfAClassIsNoClassMethod;
    [Test]
    procedure ScopedEnumValuesNeedTheTypeName;
    [Test]
    procedure MethodHeadingsAreNames;
    [Test]
    procedure OverloadsAreChosenByArgumentType;
    [Test]
    procedure HelpersForStringAndStrongAliasesAreFound;
    [Test]
    procedure GenericResultsAndFunctionReferencesHaveTypes;
    [Test]
    procedure HelperCodeSeesTheMembersOfTheHelpedType;
    [Test]
    procedure CompletionHidesWhatIsNotVisible;
    [Test]
    procedure CompletionListsNearMembersFirst;
    [Test]
    procedure CompletionFollowsGenericTypes;
    [Test]
    procedure InheritedMembersInDeeplyNestedCode;
    [Test]
    procedure RedeclaredPropertiesKeepTheirType;
    [Test]
    procedure RecordConstantFieldsAreReferences;
    [Test]
    procedure SignatureHelpCountsTheArguments;
    [Test]
    procedure RenameChangesBothHeadings;
    [Test]
    procedure RenameRefusesForeignNames;
    [Test]
    procedure HierarchyAndCallers;
    [Test]
    procedure AnUnsavedBufferCounts;
  end;

  [TestFixture]
  TLintTests = class(TProjectTests)
  private
    function Rules(const ALines: array of string): string;
    // The rules found in a unit with these lines in its implementation.
    function Found(const ALines: array of string): string;
  public
    [Test]
    procedure LocalTypeOfANestedRoutineOutlivesTheFirstWalk;
    [Test]
    procedure LeakWithoutFinally;
    [Test]
    procedure ProtectedObjectIsAccepted;
    [Test]
    procedure PointerCast;
    [Test]
    procedure SwallowedException;
    [Test]
    procedure WrongRtlName;
    [Test]
    procedure DestructorRules;
    [Test]
    procedure UsualIdiomsAreAccepted;
    [Test]
    procedure ExceptionNotRaised;
    [Test]
    procedure FormatArguments;
    [Test]
    procedure SetterRecursion;
    [Test]
    procedure SelfAssignment;
    [Test]
    procedure IfThenSideEffect;
    [Test]
    procedure SizeOfPointer;
    [Test]
    procedure HandlerOrder;
    [Test]
    procedure ConstructorOnInstance;
    [Test]
    procedure PosArgumentsSwapped;
    [Test]
    procedure RaiseInFinally;
  end;

  [TestFixture]
  TMemoryCommandTests = class(TProjectTests)
  private
    FSession: TSession;
  public
    [Setup]
    procedure Setup; override;
    [TearDown]
    procedure TearDown; override;
    [Test]
    procedure ContextShowsOnlyTheRelevantLines;
    [Test]
    procedure IndexFollowsChangedAndDeletedFiles;
    [Test]
    procedure DependenciesAndFind;
    [Test]
    procedure NotesBecomeStale;
    [Test]
    procedure BuildLogsFillTheHistory;
  end;

  [TestFixture]
  TSettingsTests = class(TProjectTests)
  private
    procedure WriteProject;
    function Read(const AConfig, APlatform: string): TProjectInfo;
  public
    [Test]
    procedure XmlWithCommentsEntitiesAndEmptyElements;
    [Test]
    procedure TheActiveConfigurationAndPlatformAreTheDefault;
    [Test]
    procedure ConditionsSelectTheSettings;
    [Test]
    procedure OptionSetsAreImported;
    [Test]
    procedure SearchPathsAreNotSearchedWithTheirSubfolders;
    [Test]
    procedure LazarusOptions;
    [Test]
    procedure DecompiledTextBecomesPascal;
    [Test]
    procedure AnOverloadSurvivesAHelperOfAnAncestor;
    [Test]
    procedure AttributesNameTheirClasses;
    [Test]
    procedure OverridesBelongToTheirVirtualMethod;
    [Test]
    procedure AnOverrideOfALibraryMethodIsNotRenamed;
    [Test]
    procedure ForwardedUpdatesAndNilledVariablesAreAccepted;
    [Test]
    procedure UnitsForUnknownNamesAreOffered;
    [Test]
    procedure ErrorsOfTheCompilerAreFoundWithoutIt;
    [Test]
    procedure ParameterListsChangeInOverridesAndCalls;
    [Test]
    procedure UnusedUnitsAreRemoved;
    [Test]
    procedure CodeIsWrittenFromDeclarationsAndUses;
  end;

  [TestFixture]
  TFormTests = class
  private
    FFolder: string;
    FWorkspace: TWorkspace;
    FFeatures: TFeatures;
    function File_(const AName: string): string;
    procedure Put(const AName: string; const ALines: array of string);
    procedure Place(const AFile, AText: string; out ALine, ACol: Integer);
    function Symbol(const AFile, AText: string): string;
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;
    [Test]
    procedure NamesOfAFormLeadToTheirDeclarations;
    [Test]
    procedure ReferencesAndRenameIncludeTheForm;
    [Test]
    procedure MissingHandlersAreReported;
    [Test]
    procedure BinaryFormsAreReadButNotRenamed;
  end;

implementation

uses
  System.IOUtils, System.Classes;

function Lines(const ALines: array of string): string;
var
  Item: string;
begin
  Result := '';
  for Item in ALines do
    Result := Result + Item + #13#10;
end;

{ TParserTests }

function TParserTests.Parse(const ALines: array of string; AFpc: Boolean): TParseResult;
var
  Profile: TProfile;
begin
  if AFpc then
    Profile := TProfile.Create(dlFpc, True)
  else
    Profile := TProfile.Create(dlDelphi, True);
  try
    Result := ParseSource(Lines(ALines), 'Sample.pas', Profile);
  finally
    Profile.Free;
  end;
end;

procedure TParserTests.Accepts(const ALines: array of string; AFpc: Boolean);
var
  Parsed: TParseResult;
  Item: TDiagnostic;
begin
  Parsed := Parse(ALines, AFpc);
  try
    for Item in Parsed.Source.Diagnostics do
      Assert.Fail(Format('line %d, column %d: %s', [Item.Line, Item.Col, Item.Message]));
    Assert.Pass;
  finally
    Parsed.Free;
  end;
end;

procedure TParserTests.Delphi12MultilineString;
begin
  Accepts(['unit Sample;', 'interface', 'const', '  Text = ''''''', '    begin end; (* { ', '    '''''';',
    'implementation', 'end.']);
end;

procedure TParserTests.Delphi13TernaryAndNegatedOperators;
begin
  Accepts(['unit Sample;', 'interface', 'implementation', 'procedure Run(A: TObject; N: Integer);', 'begin',
    '  var S := if N > 0 then ''a'' else if N < 0 then ''b'' else ''c'';', '  if A is not TComponent then',
    '    Exit;', '  if N not in [1, 2] then', '    Writeln(S);', 'end;', 'end.']);
end;

procedure TParserTests.GenericsAttributesAndAnonymousMethods;
begin
  Accepts(['unit Sample;', 'interface', 'type', '  TBox<T: class, constructor> = class', '  public type',
    '    TItem = record Value: T; end;', '  private', '    [weak] FOwner: TObject;', '  public',
    '    class function Make<U>(const [ref] A: U): TBox<T>; static;', '  end;', 'implementation',
    'class function TBox<T>.Make<U>(const A: U): TBox<T>;', 'begin',
    '  var P: TProc<Integer> := procedure(X: Integer)', '    begin', '    end;', '  Result := TBox<T>.Create;',
    'end;', 'end.']);
end;

procedure TParserTests.ConditionalCompilationFollowsTheDefines;
var
  Parsed: TParseResult;
  Tree: string;
begin
  Parsed := Parse(['unit Sample;', 'interface', '{$IFDEF MSWINDOWS}', 'var OnWindows: Integer;', '{$ELSE}',
    'this is not Pascal', '{$ENDIF}', '{$IF CompilerVersion >= 36}', 'var Modern: Integer;', '{$IFEND}',
    'implementation', 'end.'], False);
  try
    Assert.AreEqual(0, Integer(Parsed.Source.Diagnostics.Count));
    Tree := DumpTree(Parsed.Root);
    Assert.Contains(Tree, 'OnWindows');
    Assert.Contains(Tree, 'Modern');
  finally
    Parsed.Free;
  end;
end;

procedure TParserTests.FreePascalModes;
begin
  Accepts(['unit Sample;', '{$mode objfpc}{$H+}', 'interface', 'type', '  TNumbers = specialize TList<Integer>;',
    '  generic TBox<T> = class', '    Value: T;', '  end;', 'operator + (const A, B: TPoint) R: TPoint;',
    'implementation', 'operator + (const A, B: TPoint) R: TPoint;', 'begin', '  R := A;', '  R.X += B.X;',
    'end;', 'end.'], True);
end;

procedure TParserTests.FreePascalAliasControlCharactersAndBlocks;
begin
  Accepts(['unit Sample;', '{$mode objfpc}{$H+}', 'interface', 'type',
    '  TDone = reference to procedure(Code: Integer) cblock; cdecl;', 'const',
    '  Message_ = ''first''^m''second'';', 'implementation', 'function Register_: Boolean; alias : ''WSRegister'';',
    'begin', '  Result := True;', 'end;', 'end.'], True);
end;

procedure TParserTests.SubrangeBoundsStopBeforeTheInitialValue;
begin
  Accepts(['unit Sample;', 'interface', 'const', '  Steps: array[''1''..''3''] of -1..1 = (1, 0, -1);',
    'var', '  Level: 0..10 - 1 = 3;', 'implementation', 'end.']);
end;

procedure TParserTests.ControlCharactersAndSwitchesAreRead;
begin
  Accepts(['unit Sample;', 'interface', 'const', '  Break_ = ^M^J;', '{$R+}', '{$IFOPT R+}', '  Checked = 1;',
    '{$ELSE}', '  this is not read', '{$ENDIF}', '{$IF Checked = 1}', '  Again = 2;', '{$ELSE}', '  nor this',
    '{$IFEND}', 'implementation', 'end.']);
end;

procedure TParserTests.AnErrorIsReportedAndParsingGoesOn;
var
  Parsed: TParseResult;
begin
  Parsed := Parse(['unit Sample;', 'interface', 'implementation', 'procedure First;', 'begin', '  X := ;', 'end;',
    'procedure Second;', 'begin', 'end;', 'end.'], False);
  try
    Assert.IsTrue(Parsed.Source.Diagnostics.Count > 0);
    Assert.AreEqual(6, Parsed.Source.Diagnostics[0].Line);
    Assert.Contains(DumpTree(Parsed.Root), 'Second');
  finally
    Parsed.Free;
  end;
end;

procedure TParserTests.ExpressionText;
var
  Parsed: TParseResult;
begin
  Parsed := ParseExpressionText('Items[0].Name');
  try
    Assert.IsNotNull(Parsed);
  finally
    Parsed.Free;
  end;
  Assert.IsNull(ParseExpressionText(''));
end;

{ TProjectTests }

procedure TProjectTests.Setup;
var
  Id: TGUID;
begin
  CreateGUID(Id);
  // Beside the program, so that nothing is left in shared temporary folders.
  FFolder := ExtractFilePath(ParamStr(0)) + 'testdata\' + GUIDToString(Id).Substring(1, 8);
  ForceDirectories(FFolder);
end;

procedure TProjectTests.TearDown;
begin
  if TDirectory.Exists(FFolder) then
    TDirectory.Delete(FFolder, True);
end;

function TProjectTests.File_(const AName: string): string;
begin
  Result := FFolder + '\' + AName;
end;

procedure TProjectTests.Put(const AName: string; const ALines: array of string);
begin
  ForceDirectories(ExtractFilePath(File_(AName)));
  TFile.WriteAllText(File_(AName), Lines(ALines), TEncoding.UTF8);
end;

procedure TProjectTests.Place(const AName, AText: string; out ALine, ACol: Integer; AOffset: Integer);
var
  Source: TStringList;
  I, Position: Integer;
begin
  Source := TStringList.Create;
  try
    Source.LoadFromFile(File_(AName));
    for I := 0 to Source.Count - 1 do
    begin
      Position := Pos(AText, Source[I]);
      if Position > 0 then
      begin
        ALine := I + 1;
        ACol := Position + AOffset;
        Exit;
      end;
    end;
  finally
    Source.Free;
  end;
  raise Exception.Create('not found in the test source: ' + AText);
end;

procedure TProjectTests.WriteShapes;
begin
  Put('Shapes.pas', [
    'unit Shapes;', '', 'interface', '', 'uses', '  System.SysUtils, System.Generics.Collections;', '', 'type',
    '  TShape = class', '  private', '    FName: string;', '  strict private', '    FHidden: Integer;', '  public',
    '    function Area: Double; virtual; abstract;', '    function Describe(APrecision: Integer = 2): string;',
    '    procedure Scale(AFactor: Double); overload;', '    procedure Scale(AFactorX, AFactorY: Double); overload;',
    '    property Name: string read FName;', '  end;', '', '  TCircle = class(TShape)', '  public',
    '    Radius: Double;', '    function Area: Double; override;', '  end;', '',
    '  TShapeHelper = class helper for TShape', '    function Twice: Double;', '  end;', '',
    'function TotalArea(AShapes: TList<TShape>): Double;', '', 'implementation', '',
    'function TShape.Describe(APrecision: Integer): string;', 'begin',
    '  Result := Format(''%s %.*f'', [Name, APrecision, Area]);', 'end;', '',
    'procedure TShape.Scale(AFactor: Double);', 'begin', '  Scale(AFactor, AFactor);', 'end;', '',
    'procedure TShape.Scale(AFactorX, AFactorY: Double);', 'begin', 'end;', '', 'function TCircle.Area: Double;',
    'begin', '  Result := Pi * Sqr(Radius);', 'end;', '', 'function TShapeHelper.Twice: Double;', 'begin',
    '  Result := 2 * Area;', 'end;', '', 'function TotalArea(AShapes: TList<TShape>): Double;', 'begin',
    '  Result := 0;', '  for var Shape in AShapes do', '    Result := Result + Shape.Area;', 'end;', '', 'end.']);
  Put('Main.pas', [
    'unit Main;', '', 'interface', '', 'implementation', '', 'uses', '  System.Generics.Collections, Shapes;', '',
    'type', '  TOther = record', '    Name: string;', '  end;', '', 'procedure Run;', 'var', '  Other: TOther;',
    'begin', '  var Items := TList<TShape>.Create;', '  try', '    Items.Add(TCircle.Create);',
    '    var Total := TotalArea(Items);', '    Other.Name := Items[0].Name;', '    Items[0].Scale(2, 3);',
    '    Writeln(Items.First.Describe(3), Items[0].Twice, Total);', '    with Items[0] do', '      Scale(4);',
    '  finally', '    Items.Free;', '  end;', 'end;', '', 'end.']);
end;

{ TFeatureTests }

procedure TFeatureTests.Setup;
begin
  inherited;
  WriteShapes;
  FWorkspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(FFolder));
  FFeatures := TFeatures.Create(FWorkspace);
end;

procedure TFeatureTests.TearDown;
begin
  FFeatures.Free;
  FWorkspace.Free;
  inherited;
end;

function TFeatureTests.At(const AName, AText: string; AOffset: Integer): TSymbolInfo;
var
  Line, Col: Integer;
begin
  Place(AName, AText, Line, Col, AOffset);
  if not FFeatures.SymbolAt(File_(AName), Line, Col, Result) then
    Assert.Fail('nothing at ' + AText);
end;

procedure TFeatureTests.DefinitionAcrossUnits;
var
  Info: TSymbolInfo;
begin
  Info := At('Main.pas', 'TotalArea(Items)');
  Assert.AreEqual('routine', Info.Kind);
  Assert.AreEqual(File_('Shapes.pas'), Info.Declaration.FileName);
  Assert.IsTrue(Info.Implementation_.Line > Info.Declaration.Line);
  Assert.AreEqual('TCircle', At('Main.pas', 'TCircle.Create').Name);
  Assert.AreEqual('TShape.Name', At('Main.pas', 'Items[0].Name', 9).Qualified);
end;

procedure TFeatureTests.InferredAndLoopVariables;
begin
  Assert.Contains(At('Main.pas', 'Total :=').Signature, 'Double');
  Assert.AreEqual('TShape.Area', At('Shapes.pas', 'Shape.Area', 6).Qualified);
end;

procedure TFeatureTests.OverloadsAreToldApartByArguments;
begin
  Assert.Contains(At('Main.pas', 'Scale(2, 3)').Signature, 'AFactorX');
  Assert.DoesNotContain(At('Main.pas', 'Scale(4)').Signature, 'AFactorX');
end;

procedure TFeatureTests.HelpersGenericsAndWith;
begin
  Assert.AreEqual('TShapeHelper.Twice', At('Main.pas', 'Twice').Qualified);
  Assert.AreEqual('TShape.Describe', At('Main.pas', 'First.Describe', 6).Qualified);
  Assert.AreEqual('TShape.Scale', At('Main.pas', 'Scale(4)').Qualified);
end;

procedure TFeatureTests.ReferencesIgnoreSameNames;
var
  Line, Col, Count: Integer;
  Item: TReference;
begin
  Place('Shapes.pas', 'property Name', Line, Col, 9);
  Count := 0;
  for Item in FFeatures.References(File_('Shapes.pas'), Line, Col, False) do
  begin
    Inc(Count);
    // "Other.Name" on the same line is a field of another type.
    if SameText(Item.Location.FileName, File_('Main.pas')) then
      Assert.IsTrue(Item.Location.Col > 10);
  end;
  Assert.AreEqual(2, Count);
end;

procedure TFeatureTests.ImplementationsOfAVirtualMethod;
var
  Line, Col: Integer;
  Found: TArray<TSymbolInfo>;
begin
  Place('Shapes.pas', 'Area: Double; virtual', Line, Col);
  Found := FFeatures.Implementations(File_('Shapes.pas'), Line, Col);
  Assert.AreEqual(1, Integer(Length(Found)));
  Assert.AreEqual('TCircle.Area', Found[0].Qualified);
end;

procedure TFeatureTests.TypeOfAVariable;
var
  Line, Col: Integer;
  Info: TSymbolInfo;
begin
  Place('Main.pas', 'Items.Add', Line, Col);
  Assert.IsTrue(FFeatures.TypeAt(File_('Main.pas'), Line, Col, Info));
  Assert.AreEqual('TList', Info.Name);
end;

procedure TFeatureTests.TheFirstMemberOfAClassIsNoClassMethod;
begin
  Put('Small.pas', ['unit Small;', 'interface', 'type', '  TSmall = class', '    function Size: Integer;',
    '    class function Make: TSmall;', '  end;', 'implementation', 'function TSmall.Size: Integer;', 'begin',
    '  Result := 0;', 'end;', 'class function TSmall.Make: TSmall;', 'begin', '  Result := TSmall.Create;', 'end;',
    'end.']);
  Assert.AreEqual('function Size: Integer', At('Small.pas', 'Size').Signature);
  Assert.AreEqual('class function Make: TSmall', At('Small.pas', 'Make').Signature);
end;

procedure TFeatureTests.InheritedMembersInDeeplyNestedCode;
var
  Code: TArray<string>;
  I: Integer;
begin
  Code := ['unit Deep;', 'interface', 'implementation', 'uses System.Classes;', 'procedure Run;',
    'var List: TStringList;', 'begin'];
  for I := 1 to 60 do
    Code := Code + ['if True then begin'];
  Code := Code + ['List.Free;'];
  for I := 1 to 60 do
    Code := Code + ['end;'];
  Put('Deep.pas', Code + ['end;', 'end.']);
  Assert.AreEqual('TObject.Free', At('Deep.pas', 'List.Free', 5).Qualified);
end;

procedure TFeatureTests.RedeclaredPropertiesKeepTheirType;
begin
  Put('Props.pas', ['unit Props;', 'interface', 'type', '  TData = class', '    Value: Integer;', '  end;',
    '  TBase = class', '  protected', '    FData: TData;', '    property Data: TData read FData;', '  end;',
    '  TOpen = class(TBase)', '  public', '    property Data;', '  end;', 'implementation', 'procedure Run(A: TOpen);',
    'begin', '  A.Data.Value := 1;', 'end;', 'end.']);
  Assert.AreEqual('TData.Value', At('Props.pas', 'Data.Value', 5).Qualified);
end;

procedure TFeatureTests.RecordConstantFieldsAreReferences;
begin
  Put('Consts.pas', ['unit Consts;', 'interface', 'type', '  TPair = record', '    Left, Right: Integer;', '  end;',
    'const', '  Pairs: array[0..1] of TPair = ((Left: 1; Right: 2), (Left: 3; Right: 4));', 'implementation', 'end.']);
  Assert.AreEqual(2, Integer(Length(FFeatures.ReferencesOfSymbol(At('Consts.pas', 'Left, Right')))) - 1);
end;

procedure TFeatureTests.ScopedEnumValuesNeedTheTypeName;
begin
  Put('Kinds.pas', ['unit Kinds;', 'interface', 'type', '  TFault = class', '  end;', '{$SCOPEDENUMS ON}',
    '  TState = (Idle, TFault);', '{$SCOPEDENUMS OFF}', 'implementation', 'procedure Run;', 'begin', '  TFault.Create;',
    'end;', 'end.']);
  Assert.AreEqual('TFault', At('Kinds.pas', 'TFault.Create').Qualified);
end;

procedure TFeatureTests.MethodHeadingsAreNames;
begin
  Put('Heads.pas', ['unit Heads;', 'interface', 'type', '  TBox<T> = class', '    procedure Fill;', '  end;',
    'implementation', 'procedure TBox<T>.Fill;', 'begin', 'end;', 'end.']);
  Assert.AreEqual('TBox.Fill', At('Heads.pas', '.Fill;', 1).Qualified);
  Assert.AreEqual('TBox', At('Heads.pas', 'TBox<T>.Fill').Qualified);
end;

procedure TFeatureTests.OverloadsAreChosenByArgumentType;
begin
  Put('Loads.pas', ['unit Loads;', 'interface', 'procedure Put(const S: string); overload;',
    'procedure Put(N: Integer); overload;', 'implementation', 'procedure Put(const S: string);', 'begin', 'end;',
    'procedure Put(N: Integer);', 'begin', 'end;', 'procedure Run;', 'begin', '  Put(7);', 'end;', 'end.']);
  Assert.AreEqual(4, At('Loads.pas', 'Put(7)').Declaration.Line);
end;

procedure TFeatureTests.HelpersForStringAndStrongAliasesAreFound;
begin
  Put('Helps.pas', ['unit Helps;', 'interface', 'type', '  TStamp = type Double;',
    '  TText = record helper for string', '    function Loud: string;', '  end;',
    '  TStampHelp = record helper for TStamp', '    function Show: string;', '  end;', 'implementation',
    'function TText.Loud: string;', 'begin', 'end;', 'function TStampHelp.Show: string;', 'begin', 'end;',
    'procedure Run(S: string; D: TStamp);', 'begin', '  S.Loud;', '  D.Show;', 'end;', 'end.']);
  Assert.AreEqual('TText.Loud', At('Helps.pas', 'S.Loud', 2).Qualified);
  Assert.AreEqual('TStampHelp.Show', At('Helps.pas', 'D.Show', 2).Qualified);
end;

procedure TFeatureTests.GenericResultsAndFunctionReferencesHaveTypes;
begin
  Put('Makes.pas', ['unit Makes;', 'interface', 'type', '  TThing = class', '    Size: Integer;', '  end;',
    '  TMake = reference to function: TThing;', '  TUtil = class',
    '    class function First<T>(const A: T): T;', '  end;', 'implementation',
    'class function TUtil.First<T>(const A: T): T;', 'begin', 'end;', 'procedure Run(Make: TMake; X: TThing);',
    'begin', '  TUtil.First<TThing>(nil).Size := 1;', '  TUtil.First(X).Size := 2;', '  Make.Size := 3;', 'end;',
    'end.']);
  Assert.AreEqual('TThing.Size', At('Makes.pas', 'Size := 1').Qualified);
  Assert.AreEqual('TThing.Size', At('Makes.pas', 'Size := 2').Qualified);
  Assert.AreEqual('TThing.Size', At('Makes.pas', 'Size := 3').Qualified);
end;

procedure TFeatureTests.HelperCodeSeesTheMembersOfTheHelpedType;
begin
  Put('Inside.pas', ['unit Inside;', 'interface', 'type', '  TThing = class', '    Size: Integer;', '  end;',
    '  TThingHelp = class helper for TThing', '    procedure Grow;', '  end;', 'implementation',
    'procedure TThingHelp.Grow;', 'begin', '  Size := 1;', 'end;', 'end.']);
  Assert.AreEqual('TThing.Size', At('Inside.pas', 'Size := 1').Qualified);
end;

procedure TFeatureTests.CompletionHidesWhatIsNotVisible;
var
  Line, Col: Integer;
  Item: TCompletionItem;
  Names: string;
begin
  Place('Main.pas', 'First.Describe', Line, Col, 6);
  Names := ',';
  for Item in FFeatures.Completions(File_('Main.pas'), Line, Col) do
    Names := Names + Item.Name + ',';
  Assert.Contains(Names, ',Describe,');
  Assert.Contains(Names, ',Area,');
  Assert.Contains(Names, ',Twice,');
  // Private members of another unit and strict private ones stay hidden.
  Assert.DoesNotContain(Names, ',FName,');
  Assert.DoesNotContain(Names, ',FHidden,');
end;

procedure TFeatureTests.CompletionListsNearMembersFirst;
var
  Line, Col, I: Integer;
  Names: string;
  Items: TArray<TCompletionItem>;
begin
  Put('Levels.pas', ['unit Levels;', 'interface', 'type', '  TRoot = class', '    procedure Alpha;', '  end;',
    '  TLeaf = class(TRoot)', '    procedure Zulu;', '  end;', 'implementation', 'procedure TRoot.Alpha;', 'begin',
    'end;', 'procedure TLeaf.Zulu;', 'begin', 'end;', 'procedure Run(A: TLeaf);', 'begin', '  A.Zulu;', 'end;', 'end.']);
  Place('Levels.pas', 'A.Zulu', Line, Col, 2);
  Items := FFeatures.Completions(File_('Levels.pas'), Line, Col);
  Names := '';
  for I := 0 to 1 do
    Names := Names + Items[I].Name + ',';
  Assert.AreEqual('Zulu,Alpha,', Names);
end;

procedure TFeatureTests.CompletionFollowsGenericTypes;
var
  Line, Col: Integer;
  Items: TArray<TCompletionItem>;
begin
  Put('Boxes.pas', ['unit Boxes;', 'interface', 'type', '  TBox<T> = class', '    class procedure Fill;', '  end;',
    'implementation', 'class procedure TBox<T>.Fill;', 'begin', 'end;', 'procedure Run;', 'begin',
    '  TBox<TBox<Integer>>.Fill;', 'end;', 'end.']);
  Place('Boxes.pas', '>>.Fill', Line, Col, 3);
  Items := FFeatures.Completions(File_('Boxes.pas'), Line, Col);
  Assert.AreEqual('Fill', Items[0].Name);
end;

procedure TFeatureTests.SignatureHelpCountsTheArguments;
var
  Line, Col: Integer;
  Help: TSignatureHelp;
begin
  Place('Main.pas', 'Scale(2, 3)', Line, Col, 9);
  Assert.IsTrue(FFeatures.SignatureHelp(File_('Main.pas'), Line, Col, Help));
  Assert.AreEqual(2, Integer(Length(Help.Signatures)));
  Assert.AreEqual(1, Help.ActiveParameter);
  Assert.Contains(Help.Signatures[Help.ActiveSignature], 'AFactorY');
end;

procedure TFeatureTests.RenameChangesBothHeadings;
var
  Line, Col: Integer;
begin
  // The parameter: declaration, implementation heading and use in the body.
  Place('Shapes.pas', 'APrecision, Area', Line, Col, 2);
  Assert.AreEqual(3, Integer(Length(FFeatures.Rename(File_('Shapes.pas'), Line, Col, 'ADigits'))));
  // The function: both headings and the call in the other unit.
  Place('Main.pas', 'TotalArea(Items)', Line, Col);
  Assert.AreEqual(3, Integer(Length(FFeatures.Rename(File_('Main.pas'), Line, Col, 'SumOfAreas'))));
end;

procedure TFeatureTests.RenameRefusesForeignNames;
var
  Line, Col: Integer;
  Path: string;
begin
  Path := File_('Main.pas');
  Place('Main.pas', 'Items.Free', Line, Col, 6);
  Assert.WillRaise(
    procedure
    begin
      FFeatures.Rename(Path, Line, Col, 'Release');
    end, EArgumentException);
  Place('Main.pas', 'TotalArea(Items)', Line, Col);
  Assert.WillRaise(
    procedure
    begin
      FFeatures.Rename(Path, Line, Col, 'begin');
    end, EArgumentException);
end;

procedure TFeatureTests.HierarchyAndCallers;
var
  Shape: TSymbolInfo;
  Callers: TArray<TReference>;
begin
  Shape := At('Shapes.pas', 'TShape = class');
  Assert.AreEqual(1, Integer(Length(FFeatures.Subtypes(Shape))));
  Assert.AreEqual('TObject', FFeatures.Supertypes(Shape)[0].Name);
  Callers := FFeatures.Callers(At('Main.pas', 'TotalArea(Items)'));
  Assert.AreEqual(1, Integer(Length(Callers)));
  Assert.Contains(Callers[0].Container, 'Run');
end;

procedure TFeatureTests.AnUnsavedBufferCounts;
var
  Count: Integer;
  Item: TReference;
begin
  FWorkspace.SetOverlay(File_('Main.pas'), Lines(['unit Main;', 'interface', 'uses Shapes;', 'var Ring: TCircle;',
    'implementation', 'end.']));
  Count := 0;
  for Item in FFeatures.ReferencesOfSymbol(At('Shapes.pas', 'TCircle = class')) do
    if SameText(Item.Location.FileName, File_('Main.pas')) then
      Inc(Count);
  Assert.AreEqual(1, Count);
end;

{ TLintTests }

function TLintTests.Rules(const ALines: array of string): string;
var
  Workspace: TWorkspace;
  Finding: TFinding;
begin
  Put('Sample.pas', ALines);
  Workspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(FFolder));
  try
    Result := '';
    for Finding in LintFile(Workspace, File_('Sample.pas')) do
      Result := Result + Finding.Rule + ' ';
    Result := Result.Trim;
  finally
    Workspace.Free;
  end;
end;

function TLintTests.Found(const ALines: array of string): string;
begin
  var All: TArray<string> := ['unit Sample;', 'interface', 'implementation'];
  for var Line in ALines do
    All := All + [Line];
  Result := Rules(All + ['end.']);
end;

procedure TLintTests.ExceptionNotRaised;
begin
  Assert.AreEqual('exception-not-raised', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'procedure Run(const S: string; L: TStringList);',
    'begin',
    '  Exception.Create(''x'');',
    'end;']));
  Assert.AreEqual('', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'procedure Run(const S: string; L: TStringList);',
    'begin',
    '  raise Exception.Create(''x'');',
    'end;']));
end;

procedure TLintTests.FormatArguments;
begin
  Assert.AreEqual('format-args', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'procedure Run(const S: string; L: TStringList);',
    'begin',
    '  L.Add(Format(''%s %d'', [S]));',
    'end;']));
  Assert.AreEqual('', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'procedure Run(const S: string; L: TStringList);',
    'begin',
    '  L.Add(Format(''%0:s %0:s %% %*d %.2f'', [S, 4, 5, 1.5]));',
    'end;']));
end;

procedure TLintTests.SetterRecursion;
begin
  Assert.AreEqual('setter-recursion', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'type',
    '  TBox = class',
    '  private',
    '    FSize: Integer;',
    '    procedure SetSize(AValue: Integer);',
    '  public',
    '    property Size: Integer read FSize write SetSize;',
    '  end;',
    'procedure TBox.SetSize(AValue: Integer);',
    'begin',
    '  Size := AValue;',
    'end;']));
  Assert.AreEqual('', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'type',
    '  TBox = class',
    '  private',
    '    FSize: Integer;',
    '    procedure SetSize(AValue: Integer);',
    '  public',
    '    property Size: Integer read FSize write SetSize;',
    '  end;',
    'procedure TBox.SetSize(AValue: Integer);',
    'begin',
    '  FSize := AValue;',
    'end;']));
  Assert.AreEqual('', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'type',
    '  TBase = class',
    '  private',
    '    FOn: Boolean;',
    '  public',
    '    property Active: Boolean read FOn write FOn;',
    '  end;',
    '  TBox = class(TBase)',
    '  private',
    '    function GetActive: Boolean;',
    '    procedure SetActive(AValue: Boolean);',
    '  public',
    '    property Active: Boolean read GetActive write SetActive;',
    '  end;',
    'function TBox.GetActive: Boolean;',
    'begin',
    '  Result := inherited Active;',
    'end;',
    'procedure TBox.SetActive(AValue: Boolean);',
    'begin',
    '  if AValue then',
    '    Active := False;',
    'end;']));
end;

procedure TLintTests.SelfAssignment;
begin
  Assert.AreEqual('self-assignment', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'procedure Run(const S: string; L: TStringList);',
    'var I: Integer;',
    'begin',
    '  I := I;',
    'end;']));
  Assert.AreEqual('', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'procedure Run(const S: string; L: TStringList);',
    'begin',
    '  L.Capacity := L.Capacity;',
    'end;']));
end;

procedure TLintTests.IfThenSideEffect;
begin
  Assert.AreEqual('ifthen-side-effect', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'procedure Run(const S: string; L: TStringList);',
    'begin',
    '  L.Add(IfThen(L.Count > 0, L[0], ''''));',
    'end;']));
  Assert.AreEqual('', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'procedure Run(const S: string; L: TStringList);',
    'begin',
    '  L.Add(IfThen(S = '''', ''a'', S));',
    'end;']));
  Assert.AreEqual('', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'procedure Run(L: TStringList);',
    'begin',
    '  L.Add(IfThen(L.Count > 0, ''a'' + L.CommaText, ''''));',
    'end;']));
end;

procedure TLintTests.SizeOfPointer;
begin
  Assert.AreEqual('sizeof-pointer', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'type',
    '  TData = record',
    '    A: Integer;',
    '  end;',
    '  PData = ^TData;',
    'procedure Clear(P: PData);',
    'begin',
    '  FillChar(P^, SizeOf(P), 0);',
    'end;']));
  Assert.AreEqual('', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'type',
    '  TData = record',
    '    A: Integer;',
    '  end;',
    '  PData = ^TData;',
    'procedure Clear(P: PData);',
    'begin',
    '  FillChar(P^, SizeOf(P^), 0);',
    'end;']));
end;

procedure TLintTests.HandlerOrder;
begin
  Assert.AreEqual('except-handler-order', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'procedure Run(const S: string; L: TStringList);',
    'begin',
    '  try',
    '    L.Clear;',
    '  except',
    '    on E: Exception do L.Add(''a'');',
    '    on E: EConvertError do L.Add(''b'');',
    '  end;',
    'end;']));
  Assert.AreEqual('', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'procedure Run(const S: string; L: TStringList);',
    'begin',
    '  try',
    '    L.Clear;',
    '  except',
    '    on E: EConvertError do L.Add(''a'');',
    '    on E: Exception do L.Add(''b'');',
    '  end;',
    'end;']));
end;

procedure TLintTests.ConstructorOnInstance;
begin
  Assert.AreEqual('constructor-on-instance', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'procedure Run(const S: string; L: TStringList);',
    'begin',
    '  L.Create;',
    'end;']));
  Assert.AreEqual('', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'procedure Run(const S: string; L: TStringList);',
    'begin',
    '  L := TStringList.Create;',
    'end;']));
  Assert.AreEqual('', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'function Make: TStringList;',
    'begin',
    '  Result := TStringList(TStringList.NewInstance);',
    '  Result.Create;',
    'end;']));
end;

procedure TLintTests.PosArgumentsSwapped;
begin
  Assert.AreEqual('pos-arguments-swapped', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'procedure Run(const S: string; L: TStringList);',
    'begin',
    '  if Pos(S, '','') > 0 then L.Clear;',
    'end;']));
  Assert.AreEqual('', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'procedure Run(const S: string; L: TStringList);',
    'begin',
    '  if Pos('','', S) > 0 then L.Clear;',
    'end;']));
end;

procedure TLintTests.RaiseInFinally;
begin
  Assert.AreEqual('raise-in-finally', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'procedure Run(const S: string; L: TStringList);',
    'begin',
    '  try',
    '    L.Clear;',
    '  finally',
    '    raise Exception.Create(''x'');',
    '  end;',
    'end;']));
  Assert.AreEqual('', Found(['uses System.SysUtils, System.StrUtils, System.Classes;',
    'procedure Run(const S: string; L: TStringList);',
    'begin',
    '  try',
    '    L.Clear;',
    '  finally',
    '    L.Sort;',
    '  end;',
    'end;']));
end;

procedure TLintTests.LeakWithoutFinally;
begin
  Assert.AreEqual('leak-without-finally', Rules(['unit Sample;', 'interface', 'implementation',
    'uses System.Classes;', 'procedure Run;', 'begin', '  var List := TStringList.Create;', '  List.Add(''a'');',
    '  List.Free;', 'end;', 'end.']));
end;

procedure TLintTests.ProtectedObjectIsAccepted;
begin
  Assert.AreEqual('', Rules(['unit Sample;', 'interface', 'implementation', 'uses System.Classes;',
    'procedure Run;', 'begin', '  var List := TStringList.Create;', '  try', '    List.Add(''a'');', '  finally',
    '    List.Free;', '  end;', 'end;', 'end.']));
end;

procedure TLintTests.PointerCast;
begin
  Assert.AreEqual('pointer-truncation', Rules(['unit Sample;', 'interface', 'implementation',
    'procedure Run(P: Pointer);', 'begin', '  var N := Integer(P);', 'end;', 'end.']));
end;

procedure TLintTests.SwallowedException;
begin
  Assert.AreEqual('swallowed-exception', Rules(['unit Sample;', 'interface', 'implementation',
    'uses System.SysUtils;', 'procedure Run;',
    'begin', '  try', '    Abort;', '  except', '  end;', 'end;', 'end.']));
end;

procedure TLintTests.WrongRtlName;
begin
  Assert.AreEqual('unknown-rtl-name', Rules(['unit Sample;', 'interface', 'implementation',
    'uses System.Generics.Defaults;', 'procedure Run;', 'begin',
    '  var C := TStringComparer.OrdinalIgnoreCase;', 'end;', 'end.']));
end;

procedure TLintTests.DestructorRules;
begin
  Assert.AreEqual('destructor-without-override destructor-without-inherited', Rules(['unit Sample;', 'interface',
    'type', '  TThing = class', '    destructor Destroy;', '  end;', 'implementation', 'destructor TThing.Destroy;',
    'begin', 'end;', 'end.']));
end;

procedure TLintTests.UsualIdiomsAreAccepted;
begin
  Assert.AreEqual('', Rules(['unit Sample;', 'interface', 'uses System.SysUtils, System.Classes;', 'type',
    '  TThing = class',
    '    class destructor Destroy;', '  end;', 'implementation', 'class destructor TThing.Destroy;', 'begin', 'end;',
    'procedure Run(Size: NativeInt);', 'var', '  A, B: TStringList;', 'begin', '  A := nil;', '  B := nil;',
    '  try', '    A := TStringList.Create;', '    B := TStringList.Create;', '  finally', '    B.Free;',
    '    A.Free;', '  end;', '  try', '    Abort;', '  except', '    // nothing to clean up', '  end;',
    '  var Small := Integer(Size);', 'end;', 'end.']));
end;

{ TMemoryCommandTests }

procedure TMemoryCommandTests.Setup;
begin
  inherited;
  WriteShapes;
  FSession := TSession.Create(FFolder, '');
end;

procedure TMemoryCommandTests.TearDown;
begin
  FSession.Free;
  inherited;
end;

procedure TMemoryCommandTests.ContextShowsOnlyTheRelevantLines;
var
  Text: string;
begin
  Assert.IsTrue(FSession.Context('TCircle.Area', Text));
  Assert.Contains(Text, 'Pi * Sqr(Radius)');
  Assert.DoesNotContain(Text, 'TotalArea');
  Assert.IsFalse(FSession.Context('TNothing', Text));
end;

procedure TMemoryCommandTests.IndexFollowsChangedAndDeletedFiles;
var
  Text: string;
begin
  Assert.IsTrue(FSession.Index(Text));
  Assert.Contains(Text, '2 files, 2 read');
  Assert.IsTrue(FSession.Index(Text));
  Assert.Contains(Text, '2 files, 0 read');
  Put('Main.pas', ['unit Main;', 'interface', 'procedure Fresh;', 'implementation', 'procedure Fresh;', 'begin',
    'end;', 'end.']);
  FSession.Workspace.Invalidate(File_('Main.pas'));
  Assert.IsTrue(FSession.Find('Fresh', 10, Text));
  TFile.Delete(File_('Main.pas'));
  FSession.Workspace.Refresh;
  Assert.IsFalse(FSession.Find('Fresh', 10, Text));
end;

procedure TMemoryCommandTests.DependenciesAndFind;
var
  Text: string;
begin
  Assert.IsTrue(FSession.Index(Text));
  Assert.IsTrue(FSession.Dependencies('Shapes', Text));
  Assert.Contains(Text, 'System.SysUtils');
  Assert.Contains(Text, 'Main');
  Assert.IsTrue(FSession.Find('otalAr', 10, Text));
  Assert.Contains(Text, 'TotalArea');
end;

procedure TMemoryCommandTests.NotesBecomeStale;
var
  Text, Path: string;
begin
  FSession.Store.AddNote('decision', 'TCircle.Area', 'The radius is never negative');
  Assert.IsTrue(FSession.Notes('', '', Text));
  Assert.DoesNotContain(Text, 'stale');
  Path := File_('Shapes.pas');
  TFile.WriteAllText(Path, TFile.ReadAllText(Path).Replace('Pi * Sqr(Radius)', 'Pi * Radius * Radius'),
    TEncoding.UTF8);
  FSession.Workspace.Invalidate(Path);
  Assert.IsTrue(FSession.Notes('', '', Text));
  Assert.Contains(Text, 'stale');
end;

procedure TMemoryCommandTests.BuildLogsFillTheHistory;
var
  Added, Fixed: Integer;
  Text: string;
begin
  FSession.Store.ImportLog('[dcc64 Error] Main.pas(3): E2003 Undeclared identifier: ''Foo''', Added, Fixed);
  Assert.AreEqual(1, Added);
  FSession.Store.ImportLog('Success', Added, Fixed);
  Assert.AreEqual(1, Fixed);
  Assert.IsTrue(FSession.Store.SolveError(1, 'Added the unit'));
  Assert.IsTrue(FSession.History('E2003', Text));
  Assert.Contains(Text, 'Added the unit');
end;

{ TSettingsTests }

procedure TSettingsTests.WriteProject;
begin
  Put('App.dproj', [
    '<Project xmlns="http://schemas.microsoft.com/developer/msbuild/2003">',
    '  <PropertyGroup>',
    '    <Base>True</Base>',
    '    <Config Condition="''$(Config)''==''''">Release</Config>',
    '    <Platform Condition="''$(Platform)''==''''">Win64</Platform>',
    '  </PropertyGroup>',
    '  <PropertyGroup Condition="''$(Config)''==''Base'' or ''$(Base)''!=''''">',
    '    <Base>true</Base>',
    '  </PropertyGroup>',
    '  <PropertyGroup Condition="(''$(Platform)''==''Win32'' and ''$(Base)''==''true'') or ''$(Base_Win32)''!=''''">',
    '    <Base_Win32>true</Base_Win32>',
    '  </PropertyGroup>',
    '  <PropertyGroup Condition="''$(Config)''==''Debug'' or ''$(Cfg_1)''!=''''">',
    '    <Cfg_1>true</Cfg_1>',
    '  </PropertyGroup>',
    '  <PropertyGroup Condition="''$(Config)''==''Release''">',
    '    <Cfg_2>true</Cfg_2>',
    '  </PropertyGroup>',
    '  <PropertyGroup Condition="''$(Base)''!=''''">',
    '    <DCC_Define>ALWAYS;$(DCC_Define)</DCC_Define>',
    '    <DCC_UnitSearchPath>lib;missing;$(NOWHERE)\x;$(DCC_UnitSearchPath)</DCC_UnitSearchPath>',
    '    <DCC_UnitAlias>Old=New;$(DCC_UnitAlias)</DCC_UnitAlias>',
    '  </PropertyGroup>',
    '  <PropertyGroup Condition="''$(Base_Win32)''!=''''">',
    '    <DCC_Define>NARROW;$(DCC_Define)</DCC_Define>',
    '  </PropertyGroup>',
    '  <PropertyGroup Condition="''$(Cfg_1)''!=''''">',
    '    <DCC_Define>DEBUG;$(DCC_Define)</DCC_Define>',
    '  </PropertyGroup>',
    '  <PropertyGroup Condition="''$(Cfg_2)''!=''''">',
    '    <DCC_Define>RELEASE;$(DCC_Define)</DCC_Define>',
    '  </PropertyGroup>',
    '  <Import Project="shared.optset" Condition="''$(Base)''!='''' And Exists(''shared.optset'')"/>',
    '  <ItemGroup>',
    '    <DCCReference Include="other\Listed.pas"/>',
    '  </ItemGroup>',
    '</Project>']);
  Put('shared.optset', ['<Project><PropertyGroup>',
    '<DCC_Define>SHARED;$(DCC_Define)</DCC_Define>',
    '</PropertyGroup></Project>']);
  Put('lib\Direct.pas', ['unit Direct;', 'interface', 'implementation', 'end.']);
  Put('lib\sub\Nested.pas', ['unit Nested;', 'interface', 'implementation', 'end.']);
end;

function TSettingsTests.Read(const AConfig, APlatform: string): TProjectInfo;
begin
  Result := ReadDelphiProject(File_('App.dproj'), AConfig, APlatform, Default(TIdeSettings));
end;

procedure TSettingsTests.XmlWithCommentsEntitiesAndEmptyElements;
var
  Root: TXmlElement;
begin
  Root := ParseXml('<?xml version="1.0"?><!-- <no/> --><a x="1 &amp; 2"><b/><c>&lt;d&gt;<![CDATA[<e>]]></c></a>');
  try
    Assert.AreEqual('a', Root.Name);
    Assert.AreEqual('1 & 2', Root.Attribute('X'));
    Assert.AreEqual(2, Integer(Root.Children.Count));
    Assert.AreEqual('<d><e>', Root.Child('c').Text);
  finally
    Root.Free;
  end;
end;

procedure TSettingsTests.TheActiveConfigurationAndPlatformAreTheDefault;
var
  Info: TProjectInfo;
begin
  WriteProject;
  Info := Read('', '');
  Assert.AreEqual('Release', Info.Config);
  Assert.AreEqual('Win64', Info.Platform);
  Assert.AreEqual('SHARED;RELEASE;ALWAYS', string.Join(';', Info.Defines));
end;

procedure TSettingsTests.ConditionsSelectTheSettings;
var
  Info: TProjectInfo;
begin
  WriteProject;
  Info := Read('Debug', 'Win32');
  Assert.AreEqual('SHARED;DEBUG;NARROW;ALWAYS', string.Join(';', Info.Defines));
  Assert.AreEqual(1, Integer(Length(Info.SearchPaths)));
  Assert.AreEqual(File_('lib'), Info.SearchPaths[0]);
  Assert.AreEqual('Old=New', string.Join(';', Info.Aliases));
  Assert.AreEqual(File_('other\Listed.pas'), Info.Files[0]);
end;

procedure TSettingsTests.OptionSetsAreImported;
begin
  WriteProject;
  Assert.Contains(string.Join(';', Read('Debug', 'Win64').Defines), 'SHARED');
end;

procedure TSettingsTests.SearchPathsAreNotSearchedWithTheirSubfolders;
var
  Settings: TWorkspaceSettings;
  Workspace: TWorkspace;
begin
  WriteProject;
  Settings := Default(TWorkspaceSettings);
  Settings.SearchPaths := Read('', '').SearchPaths;
  Settings.Aliases := ['Older=Direct'];
  Workspace := TWorkspace.Create(Settings);
  try
    Assert.AreEqual(File_('lib\Direct.pas'), Workspace.FileOfUnit('Direct'));
    Assert.AreEqual(File_('lib\Direct.pas'), Workspace.FileOfUnit('Older'));
    Assert.AreEqual('', Workspace.FileOfUnit('Nested'));
  finally
    Workspace.Free;
  end;
end;

procedure TSettingsTests.LazarusOptions;
var
  Info: TProjectInfo;
begin
  Put('lib\Direct.pas', ['unit Direct;', 'interface', 'implementation', 'end.']);
  Put('App.lpi', ['<CONFIG><CompilerOptions>',
    '<SearchPaths><OtherUnitFiles Value="lib;$(ProjOutDir)"/></SearchPaths>',
    '<Other><CustomOptions Value="-dFIRST -O2 -dSECOND"/></Other>',
    '</CompilerOptions></CONFIG>']);
  Info := ReadLazarusProject(File_('App.lpi'));
  Assert.AreEqual('FIRST;SECOND', string.Join(';', Info.Defines));
  Assert.AreEqual(File_('lib'), Info.SearchPaths[0]);
end;

procedure TSettingsTests.DecompiledTextBecomesPascal;
var
  Text: string;
  Parsed: TParseResult;
  Profile: TProfile;
begin
  Text := CleanDcuText(Lines([
    'unit Sample;',
    'interface',
    'uses System;',
    'type',
    '  TTone = (Start, End, Center);',
    '',
    '  TCountHelper = class(TClassHelperBase)',
    '  public',
    '    function Twice (var Self: Integer): Integer; inline;',
    '  end;',
    '',
    '  TBox = class(TObject)',
    '  private',
    '    FItems: {System.Generics.Collections}TList<T>;',
    '  public',
    '    class procedure Create@; static;',
    '    constructor Create (Self: TBox; _Dv_: false..true; AOwner: TObject); virtual{@4};',
    '    procedure Add (Self: TBox; ASize: Integer;',
    '      _DC_ = 3);',
    '    property Label:string read TList`1.TBox.GetLabel;',
    '  end;',
    '',
    'var',
    '  spec var TBox.FShared: Integer;',
    '',
    'procedure Sample;']));
  Profile := TProfile.Create(dlDelphi);
  try
    Parsed := ParseSource(Text, 'Sample.pas', Profile);
    try
      Assert.AreEqual(0, Integer(Length(Parsed.Source.Diagnostics.ToArray)), Text);
    finally
      Parsed.Free;
    end;
  finally
    Profile.Free;
  end;
  Assert.Contains(Text, 'record helper for Integer');
  Assert.Contains(Text, 'procedure Add (ASize: Integer = 3);');
  Assert.Contains(Text, 'class constructor Create;');
  Assert.Contains(Text, '(Start, &End, Center)');
end;

procedure TSettingsTests.AnOverloadSurvivesAHelperOfAnAncestor;
var
  Workspace: TWorkspace;
  Features: TFeatures;
  Info: TSymbolInfo;
  Line, Col: Integer;
begin
  Put('Base.pas', ['unit Base;', 'interface', 'type',
    '  TCheck = class', '    class procedure Same(const A, B, C: string); overload;', '  end;',
    '  THelp = class helper for TObject', '    procedure Unrelated;', '  end;',
    'implementation', 'class procedure TCheck.Same(const A, B, C: string);', 'begin', 'end;',
    'procedure THelp.Unrelated;', 'begin', 'end;', 'end.']);
  Put('Use.pas', ['unit Use;', 'interface', 'uses Base;', 'implementation', 'procedure Run;', 'begin',
    '  TCheck.Same(''a'', ''b'');', 'end;', 'end.']);
  Workspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(FFolder));
  Features := TFeatures.Create(Workspace);
  try
    Place('Use.pas', 'Same', Line, Col);
    Assert.IsTrue(Features.SymbolAt(File_('Use.pas'), Line, Col, Info));
    Assert.AreEqual('TCheck.Same', Info.Qualified);
  finally
    Features.Free;
    Workspace.Free;
  end;
end;

procedure TSettingsTests.AttributesNameTheirClasses;
var
  Workspace: TWorkspace;
  Features: TFeatures;
  Info: TSymbolInfo;
  Line, Col: Integer;
begin
  Put('Marks.pas', ['unit Marks;', 'interface', 'type',
    '  MarkAttribute = class(TCustomAttribute) end;',
    '  [Mark]', '  TItem = class', '    [Mark] FValue: Integer;', '  end;', 'implementation', 'end.']);
  Workspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(FFolder));
  Features := TFeatures.Create(Workspace);
  try
    Place('Marks.pas', '[Mark]', Line, Col, 1);
    Assert.IsTrue(Features.SymbolAt(File_('Marks.pas'), Line, Col, Info), 'attribute of a type');
    Assert.AreEqual('MarkAttribute', Info.Name);
    Assert.IsTrue(Features.SymbolAt(File_('Marks.pas'), Line + 2, 6, Info), 'attribute of a field');
    Assert.AreEqual('MarkAttribute', Info.Name);
  finally
    Features.Free;
    Workspace.Free;
  end;
end;

function TFormTests.File_(const AName: string): string;
begin
  Result := FFolder + '\' + AName;
end;

procedure TFormTests.Put(const AName: string; const ALines: array of string);
begin
  TFile.WriteAllText(File_(AName), Lines(ALines), TEncoding.UTF8);
end;

procedure TFormTests.Place(const AFile, AText: string; out ALine, ACol: Integer);
var
  All: TArray<string>;
  I: Integer;
begin
  All := TFile.ReadAllLines(File_(AFile));
  for I := 0 to High(All) do
    if All[I].Contains(AText) then
    begin
      ALine := I + 1;
      ACol := All[I].IndexOf(AText) + 1;
      Exit;
    end;
  Assert.Fail(AText + ' not found in ' + AFile);
end;

function TFormTests.Symbol(const AFile, AText: string): string;
var
  Line, Col: Integer;
  Info: TSymbolInfo;
begin
  Place(AFile, AText, Line, Col);
  if FFeatures.SymbolAt(File_(AFile), Line, Col, Info) then
    Result := Info.Qualified
  else
    Result := '';
end;

procedure TFormTests.Setup;
begin
  FFolder := TPath.Combine(TPath.GetTempPath, 'badger-forms-' + TGUID.NewGuid.ToString);
  ForceDirectories(FFolder);
  Put('Controls.pas', ['unit Controls;', 'interface', 'type',
    '  TNotifyEvent = procedure(Sender: TObject) of object;',
    '  TControl = class', '  private', '    FOnClick: TNotifyEvent;',
    '  published', '    property OnClick: TNotifyEvent read FOnClick write FOnClick;', '  end;',
    '  TButton = class(TControl)', '  private', '    FDefault: Boolean;', '    FPopup: TControl;',
    '  published', '    property Default: Boolean read FDefault write FDefault;',
    '    property Popup: TControl read FPopup write FPopup;', '  end;',
    '  TForm = class(TControl)', '  end;', 'implementation', 'end.']);
  Put('Main.pas', ['unit Main;', 'interface', 'uses Controls;', 'type',
    '  TMainForm = class(TForm)', '    btnOk: TButton;', '    pmList: TControl;',
    '    procedure OkClick(Sender: TObject);', '  end;', 'var', '  MainForm: TMainForm;',
    'implementation', '{$R *.dfm}', 'procedure TMainForm.OkClick(Sender: TObject);', 'begin',
    '  btnOk.Default := True;', 'end;', 'end.']);
  Put('Main.dfm', ['object MainForm: TMainForm', '  Caption = ''Title'' +', '    ''continued''',
    '  object btnOk: TButton', '    Default = True', '    Popup = pmList', '    OnClick = OkClick',
    '    Items = <', '      item', '        OnClick = OkClick', '      end>',
    '    Data = {', '      0102}', '  end', '  object pmList: TControl', '  end', 'end']);
  FWorkspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(FFolder));
  FFeatures := TFeatures.Create(FWorkspace);
end;

procedure TFormTests.TearDown;
begin
  FFeatures.Free;
  FWorkspace.Free;
  TDirectory.Delete(FFolder, True);
end;

procedure TFormTests.NamesOfAFormLeadToTheirDeclarations;
begin
  Assert.AreEqual('TMainForm', Symbol('Main.dfm', 'TMainForm'));
  Assert.AreEqual('MainForm', Symbol('Main.dfm', 'MainForm:'));
  Assert.AreEqual('TMainForm.btnOk', Symbol('Main.dfm', 'btnOk'));
  Assert.AreEqual('TButton', Symbol('Main.dfm', 'TButton'));
  Assert.AreEqual('TButton.Default', Symbol('Main.dfm', 'Default'));
  Assert.AreEqual('TMainForm.pmList', Symbol('Main.dfm', 'pmList'));
  Assert.AreEqual('TControl.OnClick', Symbol('Main.dfm', 'OnClick'));
  Assert.AreEqual('TMainForm.OkClick', Symbol('Main.dfm', 'OkClick'));
end;

procedure TFormTests.ReferencesAndRenameIncludeTheForm;
var
  Line, Col, InForm: Integer;
  Item: TReference;
  Changes: TArray<TLocation>;
begin
  Place('Main.pas', 'OkClick', Line, Col);
  InForm := 0;
  for Item in FFeatures.References(File_('Main.pas'), Line, Col, True) do
    if Item.Location.FileName.EndsWith('.dfm') then
      Inc(InForm);
  Assert.AreEqual(2, InForm, 'both assignments of the handler');

  Changes := FFeatures.Rename(File_('Main.pas'), Line, Col, 'AcceptClick');
  Assert.AreEqual(4, Integer(Length(Changes)), 'declaration, implementation and two places of the form');

  Place('Main.pas', 'btnOk', Line, Col);
  InForm := 0;
  for var Change in FFeatures.Rename(File_('Main.pas'), Line, Col, 'btnAccept') do
    if Change.FileName.EndsWith('.dfm') then
      Inc(InForm);
  Assert.AreEqual(1, InForm, 'the component');
end;

procedure TFormTests.MissingHandlersAreReported;
var
  Findings: TArray<TFinding>;
begin
  Assert.AreEqual(0, Integer(Length(LintFile(FWorkspace, File_('Main.dfm')))), 'a complete form');
  Put('Main.dfm', ['object MainForm: TMainForm', '  object btnOk: TButton', '    OnClick = GoneClick',
    '  end', 'end']);
  Findings := LintFile(FWorkspace, File_('Main.dfm'));
  Assert.AreEqual(1, Integer(Length(Findings)));
  Assert.AreEqual(3, Findings[0].Line);
  Assert.Contains(Findings[0].Message, 'GoneClick');
  var Shown := False;
  for var Finding in LintFile(FWorkspace, File_('Main.pas')) do
    Shown := Shown or (Finding.Rule = 'form') and (Finding.Line = 5) and Finding.Message.Contains('Main.dfm(3)');
  Assert.IsTrue(Shown, 'the finding at the class of the form');
end;

procedure TFormTests.BinaryFormsAreReadButNotRenamed;
var
  Line, Col: Integer;
  Text: TStringStream;
  Binary: TMemoryStream;
begin
  Text := TStringStream.Create(Lines(['object MainForm: TMainForm', '  object btnOk: TButton',
    '    OnClick = GoneClick', '  end', 'end']));
  Binary := TMemoryStream.Create;
  try
    ObjectTextToBinary(Text, Binary);
    Binary.SaveToFile(File_('Main.dfm'));
  finally
    Binary.Free;
    Text.Free;
  end;
  Assert.AreEqual(1, Integer(Length(LintFile(FWorkspace, File_('Main.dfm')))));
  Place('Main.pas', 'btnOk', Line, Col);
  Assert.WillRaise(
    procedure
    begin
      FFeatures.Rename(File_('Main.pas'), Line, Col, 'btnAccept');
    end, EArgumentException);
end;

procedure TSettingsTests.OverridesBelongToTheirVirtualMethod;
var
  Session: TSession;
  Features: TFeatures;
  Workspace: TWorkspace;
  Text: string;
  Line, Col: Integer;
  Files: string;
begin
  Put('Base.pas', ['unit Base;', 'interface', 'type',
    '  TBase = class', '    function Name(A: Integer): string; virtual;', '  end;',
    '  TOther = class', '    function Name(A: Integer): string; virtual;', '  end;',
    'implementation', 'function TBase.Name(A: Integer): string;', 'begin', 'end;',
    'function TOther.Name(A: Integer): string;', 'begin', 'end;', 'end.']);
  Put('Sub.pas', ['unit Sub;', 'interface', 'uses Base;', 'type',
    '  TMiddle = class(TBase)', '  end;',
    '  TLeaf = class(TMiddle)', '    function Name(A: Integer): string; override;', '  end;',
    'procedure Run(ABase: TBase);', 'implementation',
    'function TLeaf.Name(A: Integer): string;', 'begin', 'end;',
    'procedure Run(ABase: TBase);', 'begin', '  ABase.Name(1);', 'end;', 'end.']);

  Session := TSession.Create(FFolder, '', False);
  try
    Assert.IsTrue(Session.References('TBase.Name', Text));
    Assert.Contains(Text, 'override method TLeaf.Name');
    Assert.IsFalse(Text.Contains('TOther'), Text);
    Assert.IsTrue(Session.References('TLeaf.Name', Text));
    Assert.Contains(Text, 'overridden method TBase.Name');
    Assert.IsTrue(Session.Callers('TLeaf.Name', Text));
    Assert.Contains(Text, 'Run');
    Assert.IsTrue(Session.Impact('TLeaf.Name', 1, Text));
    Assert.Contains(Text, 'overridden TBase.Name');
    Assert.Contains(Text, 'Run');
  finally
    Session.Free;
  end;

  // Renaming at the override changes the base method and the call through it.
  Workspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(FFolder));
  Features := TFeatures.Create(Workspace);
  try
    Place('Sub.pas', 'Name', Line, Col);
    Files := '';
    for var Change in Features.Rename(File_('Sub.pas'), Line, Col, 'Title') do
      Files := Files + ExtractFileName(Change.FileName) + ':' + Change.Line.ToString + ' ';
    Assert.Contains(Files, 'Base.pas:5');
    Assert.Contains(Files, 'Base.pas:11');
    Assert.Contains(Files, 'Sub.pas:17');
    Assert.IsFalse(Files.Contains('Base.pas:8'), Files);
  finally
    Features.Free;
    Workspace.Free;
  end;
end;

procedure TSettingsTests.AnOverrideOfALibraryMethodIsNotRenamed;
var
  Features: TFeatures;
  Workspace: TWorkspace;
  Line, Col: Integer;
begin
  Put('Own.pas', ['unit Own;', 'interface', 'uses System.Classes;', 'type',
    '  TOwn = class(TStringList)', '    procedure Clear; override;', '  end;',
    'implementation', 'procedure TOwn.Clear;', 'begin', 'end;', 'end.']);
  Workspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(FFolder));
  Features := TFeatures.Create(Workspace);
  try
    Place('Own.pas', 'Clear', Line, Col);
    Assert.WillRaise(
      procedure
      begin
        Features.Rename(File_('Own.pas'), Line, Col, 'Wipe');
      end, EArgumentException);
  finally
    Features.Free;
    Workspace.Free;
  end;
end;

procedure TSettingsTests.ForwardedUpdatesAndNilledVariablesAreAccepted;
var
  Workspace: TWorkspace;
  Rules: string;
begin
  Put('Quiet.pas', ['unit Quiet;', 'interface', 'uses System.Classes;', 'procedure Run(A, B: TStrings);',
    'procedure BeginUpdate(A: TStrings);', 'implementation',
    'procedure BeginUpdate(A: TStrings);', 'begin', '  A.BeginUpdate;', 'end;',
    'procedure Run(A, B: TStrings);', 'var L: TStringList;', 'begin',
    '  A.BeginUpdate;', '  B.BeginUpdate;', '  try', '    A.Clear;', '  finally', '    B.EndUpdate;',
    '    A.EndUpdate;', '  end;', '  L := nil;', '  try', '    L.Free;', '    L := nil;',
    '    L := TStringList.Create;', '  finally', '    L.Free;', '  end;', 'end;', 'end.']);
  Put('Loud.pas', ['unit Loud;', 'interface', 'uses System.Classes;', 'procedure Run(A: TStrings);',
    'implementation', 'procedure Run(A: TStrings);', 'begin', '  A.BeginUpdate;', '  A.Clear;',
    '  A.EndUpdate;', 'end;', 'end.']);
  Workspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(FFolder));
  try
    Rules := '';
    for var Finding in LintFile(Workspace, File_('Quiet.pas')) do
      Rules := Rules + Finding.Rule + ':' + Finding.Line.ToString + ' ';
    Assert.AreEqual('', Rules);
    for var Finding in LintFile(Workspace, File_('Loud.pas')) do
      Rules := Rules + Finding.Rule + ':' + Finding.Line.ToString + ' ';
    Assert.AreEqual('update-without-finally:8 ', Rules);
  finally
    Workspace.Free;
  end;
end;

procedure TSettingsTests.UnitsForUnknownNamesAreOffered;
var
  Workspace: TWorkspace;
  Imports: TImports;

  // The text of a file after the changes for its first unknown name.
  function Fixed(const AName, AExpectedUnit: string): string;
  var
    Missing: TArray<TMissingName>;
    Units: TArray<string>;
    Edits: TArray<TImportEdit>;
    Lines_: TStringList;
  begin
    Missing := Imports.Unresolved(File_(AName));
    Assert.IsTrue(Missing <> nil, 'no unknown name in ' + AName);
    Units := Imports.UnitsFor(File_(AName), Missing[0]);
    Assert.IsTrue(MatchText(AExpectedUnit, Units), AExpectedUnit + ' not offered: ' + string.Join(',', Units));
    Edits := Imports.Edits(File_(AName), AExpectedUnit, Missing[0].InInterface);
    Lines_ := TStringList.Create;
    try
      Lines_.LoadFromFile(File_(AName));
      // From the back, so that positions stay valid.
      TArray.Sort<TImportEdit>(Edits, TComparer<TImportEdit>.Construct(
        function(const ALeft, ARight: TImportEdit): Integer
        begin
          Result := ARight.Line - ALeft.Line;
          if Result = 0 then
            Result := ARight.Col - ALeft.Col;
        end));
      for var Change in Edits do
      begin
        var Head := Copy(Lines_[Change.Line - 1], 1, Change.Col - 1);
        var Tail := Copy(Lines_[Change.EndLine - 1], Change.EndCol, MaxInt);
        for var I := Change.EndLine - 1 downto Change.Line do
          Lines_.Delete(I);
        Lines_[Change.Line - 1] := Head + Change.NewText + Tail;
      end;
      Result := Lines_.Text;
    finally
      Lines_.Free;
    end;
  end;

begin
  Put('Tools.pas', ['unit Tools;', 'interface', 'type', '  TTone = (toneLow, toneHigh);',
    '  THelper<T> = class', '  end;', 'function Twice(A: Integer): Integer;', 'implementation',
    'function Twice(A: Integer): Integer;', 'begin', '  Result := A * 2;', 'end;', 'end.']);
  Put('Plain.pas', ['unit Plain;', 'interface', 'implementation', 'procedure Run;', 'begin', '  Twice(1);', 'end;',
    'end.']);
  Put('Listed.pas', ['unit Listed;', 'interface', 'uses System.SysUtils;', 'implementation',
    'uses System.Classes, Tools;', 'procedure Run;', 'begin', '  var T := toneHigh;', 'end;', 'end.']);
  Put('Moved.pas', ['unit Moved;', 'interface', 'var Value: TTone;', 'implementation',
    'uses Tools, System.SysUtils;', 'end.']);
  Put('Extra.pas', ['unit Extra;', 'interface', 'type', '  TCount = record helper for Integer',
    '    function Doubled: Integer;', '  end;', 'implementation', 'function TCount.Doubled: Integer;', 'begin',
    '  Result := Self * 2;', 'end;', 'end.']);
  Put('Helped.pas', ['unit Helped;', 'interface', 'implementation', 'procedure Run(A: Integer);', 'begin',
    '  A.Doubled;', 'end;', 'end.']);
  Put('Flat.pas', ['unit Flat;', 'interface', 'type', '  TBox = class', '  end;', 'implementation', 'end.']);
  Put('Typed.pas', ['unit Typed;', 'interface', 'type', '  TBox<T> = class', '  end;', 'implementation', 'end.']);
  Put('Boxed.pas', ['unit Boxed;', 'interface', 'implementation', 'var Value: TBox<Integer>;', 'end.']);
  Workspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(FFolder));
  Imports := TImports.Create(Workspace);
  try
    Assert.Contains(Fixed('Plain.pas', 'Tools'), 'implementation' + sLineBreak + sLineBreak + 'uses' + sLineBreak +
      '  Tools;');
    Assert.IsTrue(Imports.Unresolved(File_('Listed.pas')) = nil, 'a used unit is enough');
    Assert.Contains(Fixed('Helped.pas', 'Extra'), '  Extra;');
    var Missing := Imports.Unresolved(File_('Boxed.pas'));
    Assert.AreEqual('Typed', string.Join(',', Imports.UnitsFor(File_('Boxed.pas'), Missing[0])));
    var Text := Fixed('Moved.pas', 'Tools');
    Assert.Contains(Text, 'interface' + sLineBreak + sLineBreak + 'uses' + sLineBreak + '  Tools;');
    Assert.Contains(Text, 'uses System.SysUtils;');
  finally
    Imports.Free;
    Workspace.Free;
  end;
end;

procedure TSettingsTests.ErrorsOfTheCompilerAreFoundWithoutIt;

  function Found(const AName: string): string;
  begin
    var Workspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(FFolder));
    try
      Result := '';
      for var Problem in Diagnose(Workspace, File_(AName)) do
        Result := Result + Format('%d:%s ', [Problem.Line, Problem.Rule]);
      Result := Result.TrimRight;
    finally
      Workspace.Free;
    end;
  end;

begin
  Put('Base.pas', ['unit Base;', 'interface', 'type', '  TBase = class', '    procedure Take(A: Integer; B: Integer = 0);',
    '  end;', 'implementation', 'procedure TBase.Take(A: Integer; B: Integer);', 'begin', 'end;', 'end.']);
  Put('Wrong.pas', ['unit Wrong;', 'interface', 'uses Base;', 'implementation', 'procedure Run(A: TBase);', 'begin',
    '  A.Take(1);', '  A.Take(1, 2);', '  A.Take(1, 2, 3);', '  A.Missing;', '  Nowhere := 1;', 'end;', 'end.']);
  // Where not everything that could declare a name is known, nothing is said.
  Put('Unsure.pas', ['unit Unsure;', 'interface', 'uses Base, NoSuchUnit;', 'implementation', 'procedure Run;',
    'begin', '  Nowhere := 1;', 'end;', 'end.']);
  Put('Open.pas', ['unit Open;', 'interface', 'type', '  TChild = class(TFromElsewhere)', '    procedure Run;',
    '  end;', 'implementation', 'procedure TChild.Run;', 'begin', '  Inherited_ := 1;', 'end;', 'end.']);
  Put('Types.pas', ['unit Types;', 'interface', 'type', '  TCar = class', '  end;', '  TDog = class', '  end;',
    '  TPuppy = class(TDog)', '  end;', 'implementation', 'procedure Run(A: TDog; B: TPuppy; C: TCar);', 'var',
    '  I: Integer;', '  D: Double;', '  S: string;', '  F: Boolean;', 'begin', '  I := ''text'';', '  S := 5;',
    '  I := D;', '  F := 1;', '  A := C;', '  D := I;', '  S := ''x'';', '  A := B;', '  A := nil;', '  I := $FF;',
    'end;', 'end.']);
  Assert.AreEqual('18:incompatible-types 19:incompatible-types 20:incompatible-types 21:incompatible-types ' +
    '22:incompatible-types', Found('Types.pas'));
  Assert.AreEqual('9:argument-count 10:undeclared-identifier 11:undeclared-identifier', Found('Wrong.pas'));
  Assert.AreEqual('', Found('Unsure.pas'));
  Assert.AreEqual('', Found('Open.pas'));
end;

procedure TSettingsTests.ParameterListsChangeInOverridesAndCalls;
var
  Workspace: TWorkspace;
  Features: TFeatures;
  Values: TStringList;

  Change, Refused: TFunc<string, string, Boolean>;
begin
  Put('Shape.pas', ['unit Shape;', 'interface', 'type', '  TShape = class',
    '    procedure Move(X: Integer; const Note: string = ''''); virtual;', '    procedure Stay(A: Integer);', '  end;',
    '  TDot = class(TShape)', '    procedure Move(X: Integer; const Note: string = ''''); override;', '  end;',
    'implementation', 'procedure TShape.Move(X: Integer; const Note: string);', 'begin', 'end;',
    'procedure TShape.Stay(A: Integer);', 'begin', '  A := A + 1;', 'end;',
    'procedure TDot.Move(X: Integer; const Note: string);', 'begin', '  inherited Move(X, Note);', 'end;', 'end.']);
  Put('Use.pas', ['unit Use;', 'interface', 'implementation', 'uses Shape;', 'procedure Run(S: TShape; D: TDot);',
    'begin', '  S.Move(1);', '  D.Move(2, ''two'');', '  S.Stay(3);', 'end;', 'end.']);
  Workspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(FFolder));
  Features := TFeatures.Create(Workspace);
  Values := TStringList.Create;
  try
    // Writes the changes; False if they are refused.
    Change :=
      function(AName, AParameters: string): Boolean
      begin
        var Found := Features.Lookup(AName);
        Result := Length(Found) = 1;
        if Result then
          try
            ApplyChanges(ChangeSignature(Workspace, Features, Found[0], AParameters, Values));
          except
            on EArgumentException do
              Result := False;
          end;
      end;
    Refused :=
      function(AName, AParameters: string): Boolean
      begin
        Result := not Change(AName, AParameters);
      end;
    Assert.IsTrue(Refused('TShape.Move', 'X: Integer; Y: Integer'), 'a new parameter without value');
    Assert.IsTrue(Refused('TShape.Stay', ''), 'the body uses the parameter');
    Values.Add('Y=0');
    Assert.IsTrue(Change('TShape.Move', 'X, Y: Integer; const Note: string = '''''));
    var Text := TFile.ReadAllText(File_('Shape.pas'));
    Assert.Contains(Text, 'procedure Move(X: Integer; Y: Integer; const Note: string = ''''); virtual;');
    Assert.Contains(Text, 'procedure Move(X: Integer; Y: Integer; const Note: string = ''''); override;');
    Assert.Contains(Text, 'procedure TDot.Move(X: Integer; Y: Integer; const Note: string);');
    Assert.Contains(Text, 'inherited Move(X, 0, Note);');
    Text := TFile.ReadAllText(File_('Use.pas'));
    Assert.Contains(Text, 'S.Move(1, 0);');
    Assert.Contains(Text, 'D.Move(2, 0, ''two'');');
  finally
    Values.Free;
    Features.Free;
    Workspace.Free;
  end;
end;

procedure TSettingsTests.UnusedUnitsAreRemoved;
var
  Units: TArray<string>;
begin
  Put('Needed.pas', ['unit Needed;', 'interface', 'type', '  TThing = class', '  end;', 'implementation', 'end.']);
  Put('Idle.pas', ['unit Idle;', 'interface', 'type', '  TOther = class', '  end;', 'implementation', 'end.']);
  Put('Starts.pas', ['unit Starts;', 'interface', 'implementation', 'initialization', 'end.']);
  Put('Top.pas', ['unit Top;', 'interface', 'uses Idle, Needed, Starts;', 'var Value: TThing;', 'implementation', 'end.']);
  var Workspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(FFolder));
  try
    ApplyChanges(UnusedUnits(Workspace, File_('Top.pas'), Units));
    Assert.AreEqual('Idle', string.Join(',', Units));
    Assert.Contains(TFile.ReadAllText(File_('Top.pas')), 'uses Needed, Starts;');
  finally
    Workspace.Free;
  end;
end;

procedure TSettingsTests.CodeIsWrittenFromDeclarationsAndUses;
var
  Workspace: TWorkspace;
  Features: TFeatures;
  Names: TArray<string>;

  procedure Apply(const AChanges: TArray<TChange>);
  begin
    Assert.IsTrue(AChanges <> nil);
    ApplyChanges(AChanges);
    Workspace.Invalidate(File_('Make.pas'));
  end;

  function Text: string;
  begin
    Result := TFile.ReadAllText(File_('Make.pas'));
  end;

  function LineWith(const APart: string): Integer;
  begin
    var Lines_ := Text.Split([#10]);
    for var I := 0 to High(Lines_) do
      if Lines_[I].Contains(APart) then
        Exit(I + 1);
    Result := 0;
  end;

begin
  Put('Make.pas', ['unit Make;', 'interface', 'type', '  TKeep = class', '  private', '    FNext: TLast;',
    '  end;', '  TLast = class', '  end;', '  TMade = class', '  public', '    procedure Idle;',
    '    procedure Run;', '    property Size: Integer read FSize write SetSize;', '  end;', 'implementation',
    'procedure TMade.Idle;', 'begin', 'end;', 'procedure TMade.Run;', 'begin', '  Count := 1;',
    '  Count := Count + 1;', '  Size := Count;', 'end;', 'end.']);
  Workspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(FFolder));
  Features := TFeatures.Create(Workspace);
  try
    Apply(AddForwards(Workspace, File_('Make.pas'), Names));
    Assert.Contains(Text, '  TLast = class;');
    Apply(CompleteCode(Workspace, File_('Make.pas'), 'TMade', Names));
    Assert.Contains(Text, 'FSize: Integer;');
    Assert.Contains(Text, 'procedure TMade.SetSize(const Value: Integer);');
    Apply(DeclareVariable(Workspace, File_('Make.pas'), 'Count', '', LineWith('Count := 1')));
    Assert.Contains(Text, 'Count: Integer;');
    var First := LineWith('Count := Count + 1');
    Apply(ExtractMethod(Workspace, File_('Make.pas'), First, First + 1, 'Finish'));
    Assert.Contains(Text, 'procedure TMade.Finish(var Count: Integer);');
    Assert.Contains(Text, '  Finish(Count);');
    Apply(AddMember(Workspace, File_('Make.pas'), 'TMade', 'function Half: Integer', '  Result := 2;', ''));
    Assert.Contains(Text, 'function TMade.Half: Integer;');
    Apply(ReplaceRoutine(Workspace, File_('Make.pas'), 'TMade.Half',
      'function TMade.Half: Integer;'#10'begin'#10'  Result := 3;'#10'end;'));
    Assert.Contains(Text, 'Result := 3;');
    Apply(RemoveEmptyMethods(Workspace, Features, File_('Make.pas'), Names));
    Assert.DoesNotContain(Text, 'Idle');
    Assert.AreEqual(0, Integer(Length(Diagnose(Workspace, File_('Make.pas')))), Text);
  finally
    Features.Free;
    Workspace.Free;
  end;
end;

procedure TLintTests.LocalTypeOfANestedRoutineOutlivesTheFirstWalk;
begin
  Put('Sample.pas', ['unit Sample;', 'interface', 'implementation', 'procedure Outer;', '  procedure Inner;', '  type',
    '    TItem = record', '      Value: Integer;', '    end;', '  var', '    Item: TItem;', '  begin',
    '    Item.Value := 1;', '  end;', 'begin', '  Inner;', 'end;', 'end.']);
  var Workspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(FFolder));
  try
    for var Walk := 1 to 3 do
      LintFile(Workspace, File_('Sample.pas'));
    Assert.Pass;
  finally
    Workspace.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TSettingsTests);
  TDUnitX.RegisterTestFixture(TFormTests);
  TDUnitX.RegisterTestFixture(TParserTests);
  TDUnitX.RegisterTestFixture(TFeatureTests);
  TDUnitX.RegisterTestFixture(TLintTests);
  TDUnitX.RegisterTestFixture(TMemoryCommandTests);

end.
