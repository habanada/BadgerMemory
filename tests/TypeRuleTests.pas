// SPDX-FileCopyrightText: 2026 Selahattin Erkoc
// SPDX-License-Identifier: MIT
unit TypeRuleTests;

interface

uses
  DUnitX.TestFramework;

type
  // Errors that need types: every wrong line has to be reported, and no line beside it.
  [TestFixture]
  TTypeRuleTests = class
  private
    FFolder: string;
    function Found(const AText: array of string): string;
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;
    [Test]
    procedure Conditions;
    [Test]
    procedure Operands;
    [Test]
    procedure Arguments;
    [Test]
    procedure Assignments;
    [Test]
    procedure UnknownMembers;
    [Test]
    procedure CaseAndRaise;
    [Test]
    procedure Overrides;
    [Test]
    procedure InterfaceMethods;
    [Test]
    procedure ValidCodeThatResemblesAnError;
  end;

implementation

uses
  System.SysUtils, System.IOUtils, BadgerMemory.Workspace, BadgerMemory.Diagnose;

const
  // The unit under test starts with these lines; the text of a test follows from line 13.
  Head: array[0..11] of string = (
    'unit Sample;',
    'interface',
    'type',
    '  TColor = (red, green);',
    '  TObjectBase = class(TObject)',
    '    procedure Paint; virtual;',
    '    procedure Stay;',
    '  end;',
    '  IRun = interface',
    '    procedure Run;',
    '  end;',
    'implementation');

procedure TTypeRuleTests.Setup;
begin
  FFolder := TPath.Combine(TPath.GetTempPath, 'badger-types-' + TGUID.NewGuid.ToString);
  TDirectory.CreateDirectory(FFolder);
end;

procedure TTypeRuleTests.TearDown;
begin
  if TDirectory.Exists(FFolder) then
    TDirectory.Delete(FFolder, True);
end;

// "line:rule" of every finding, with the lines counted within AText from 1.
function TTypeRuleTests.Found(const AText: array of string): string;
var
  Source, Line, FileName: string;
begin
  Source := '';
  for Line in Head do
    Source := Source + Line + #13#10;
  Source := Source + 'procedure TObjectBase.Paint;'#13#10'begin'#13#10'end;'#13#10 +
    'procedure TObjectBase.Stay;'#13#10'begin'#13#10'end;'#13#10;
  for Line in AText do
    Source := Source + Line + #13#10;
  Source := Source + 'end.'#13#10;
  FileName := TPath.Combine(FFolder, 'Sample.pas');
  TFile.WriteAllText(FileName, Source);
  var Workspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(FFolder));
  try
    Result := '';
    for var Problem in Diagnose(Workspace, FileName) do
      Result := Trim(Result + ' ' + Format('%d:%s', [Problem.Line - Length(Head) - 6, Problem.Rule]));
  finally
    Workspace.Free;
  end;
end;

procedure TTypeRuleTests.Conditions;
begin
  Assert.AreEqual('6:boolean-expected 8:boolean-expected 11:boolean-expected', Found(
    ['procedure Use;', 'var', '  I: Integer;', '  S: string;', 'begin', '  if I then', '    I := 1;',
     '  while S do', '    I := 2;', '  repeat', '  until I;', 'end;']));
end;

procedure TTypeRuleTests.Operands;
begin
  Assert.AreEqual('6:incompatible-types 7:incompatible-types', Found(
    ['procedure Use;', 'var', '  I: Integer;', '  S: string;', 'begin', '  I := I + S;',
     '  I := I - ''ab'';', 'end;']));
end;

procedure TTypeRuleTests.Arguments;
begin
  Assert.AreEqual('8:argument-count 9:incompatible-types 10:not-assignable', Found(
    ['procedure Take(A: Integer);', 'begin', 'end;', 'procedure Fill(var A: Integer);', 'begin', 'end;', 'begin',
     '  Take;', '  Take(''abc'');', '  Fill(5);']));
end;

procedure TTypeRuleTests.Assignments;
begin
  Assert.AreEqual('9:incompatible-types 10:incompatible-types 11:not-assignable', Found(
    ['procedure Act;', 'begin', 'end;', 'procedure Use;', 'var', '  I: Integer;', '  B: Boolean;', 'begin',
     '  I := nil;', '  B := 1;', '  Act := 1;', 'end;']));
end;

procedure TTypeRuleTests.UnknownMembers;
begin
  Assert.AreEqual('6:undeclared-identifier 7:undeclared-identifier', Found(
    ['procedure Use;', 'var', '  C: TColor;', '  I: Integer;', 'begin', '  C := TColor.gamma;', '  I.Free;', 'end;']));
end;

procedure TTypeRuleTests.CaseAndRaise;
begin
  Assert.AreEqual('5:incompatible-types 9:incompatible-types 11:class-type-expected', Found(
    ['procedure Use(const S: string);', 'var', '  I: Integer;', 'begin', '  case S of', '    ''a'': I := 1;',
     '  end;', '  case S[1] of', '    1: I := 1;', '  end;', '  raise 5;', 'end;']));
end;

procedure TTypeRuleTests.Overrides;
begin
  Assert.AreEqual('3:override-without-base 4:override-without-base', Found(
    ['type', '  TChild = class(TObjectBase)', '    procedure Stay; override;', '    procedure Gone; override;',
     '    procedure Paint; override;', '  end;', 'procedure TChild.Stay;', 'begin', 'end;', 'procedure TChild.Gone;',
     'begin', 'end;', 'procedure TChild.Paint;', 'begin', 'end;']));
end;

procedure TTypeRuleTests.InterfaceMethods;
begin
  Assert.AreEqual('2:interface-method-missing', Found(
    ['type', '  TBare = class(TInterfacedObject, IRun)', '  end;']));
  Assert.AreEqual('', Found(
    ['type', '  TRunner = class(TInterfacedObject)', '    procedure Run;', '  end;',
     '  TChild = class(TRunner, IRun)', '  end;', 'procedure TRunner.Run;', 'begin', 'end;']));
end;

procedure TTypeRuleTests.ValidCodeThatResemblesAnError;
begin
  Assert.AreEqual('', Found(
    ['type', '  TList = class', '    function GetItem(A: Integer): string;',
     '    property Items[A: Integer]: string read GetItem; default;', '  end;', '  TRec = record',
     '    Count: Boolean;', '  end;', 'function TList.GetItem(A: Integer): string;', 'begin',
     '  if Items[1] = ''abc'' then', '    Result := Self[2] + ''x'';', 'end;', 'procedure Use;', 'var', '  R: TRec;',
     '  Count: Integer;', '  S: string;', '  D: Double;', 'begin', '  Count := 0;', '  with R do', '    if Count then',
     '      Count := True;', '  S := ''abc'';', '  S := S + S[1] + ''a'' + #13;', '  D := Count + 1.5;',
     '  if S[1] = ''a'' then', '    D := Count;', 'end;']));
end;

initialization
  TDUnitX.RegisterTestFixture(TTypeRuleTests);

end.
