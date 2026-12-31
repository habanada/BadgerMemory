// SPDX-FileCopyrightText: 2026 Selahattin Erkoc
// SPDX-License-Identifier: MIT
unit RecoveryTests;

interface

uses
  DUnitX.TestFramework;

type
  // A broken method must not hide the methods behind it.
  [TestFixture]
  TRecoveryTests = class
  private
    procedure Recovers(const ALines: array of string);
  public
    [Test]
    procedure MissingEndOfMethod;
    [Test]
    procedure MissingEndOfInnerBlock;
    [Test]
    procedure TryWithoutEnd;
    [Test]
    procedure EndTooMany;
    [Test]
    procedure AsmWithoutEnd;
    [Test]
    procedure HeadingWithoutBody;
    [Test]
    procedure HalfTypedHeading;
    [Test]
    procedure UnterminatedString;
    [Test]
    procedure DoubleQuotes;
    [Test]
    procedure ComparisonAsStatement;
  end;

  [TestFixture]
  TTreeRuleTests = class
  private
    function Rules(const ALines: array of string): string;
  public
    [Test]
    procedure ParameterType;
    [Test]
    procedure ParameterName;
    [Test]
    procedure ModifierAdded;
    [Test]
    procedure MissingBody;
    [Test]
    procedure UndeclaredBody;
    [Test]
    procedure BodyTwice;
    [Test]
    procedure DeclaredTwice;
    [Test]
    procedure OverloadMissing;
    [Test]
    procedure LocalTwice;
    [Test]
    procedure BreakOutsideLoop;
    [Test]
    procedure ExitWithValue;
    [Test]
    procedure LoopVariableAssigned;
    [Test]
    procedure ConstantAssigned;
    [Test]
    procedure DuplicateCaseLabel;
    [Test]
    procedure ShortImplementation;
    [Test]
    procedure QualifiedAndAliasType;
    [Test]
    procedure AnonymousMethods;
    [Test]
    procedure TextBlock;
    [Test]
    procedure BreakInLoop;
    [Test]
    procedure OverridingOverloads;
    [Test]
    procedure OperatorBesideClassMethod;
  end;

implementation

uses
  System.SysUtils, BadgerMemory.Ast, BadgerMemory.Parser, BadgerMemory.Preprocessor, BadgerMemory.TreeRules;

function Parse(const ALines: array of string): TParseResult;
var
  Text, Line: string;
begin
  Text := '';
  for Line in ALines do
    Text := Text + Line + #13#10;
  var Profile := TProfile.Create(dlDelphi, True);
  try
    Result := ParseSource(Text, 'Sample.pas', Profile);
  finally
    Profile.Free;
  end;
end;

// The implementation of the last method, Gamma, has to be in the tree as a routine of its own.
function HasGamma(ANode: TNode): Boolean;
begin
  if (ANode.Kind = nkRoutine) and SameText(ANode.Name, 'TFoo.Gamma') then
    Exit(True);
  for var I := 0 to ANode.Count - 1 do
    if (ANode[I].Kind in [nkUnit, nkImplementationSection, nkRoutine]) and HasGamma(ANode[I]) then
      Exit(ANode.Kind <> nkRoutine);
  Result := False;
end;

procedure TRecoveryTests.Recovers(const ALines: array of string);
begin
  var Parsed := Parse(ALines);
  try
    Assert.IsTrue(Parsed.Source.Diagnostics.Count > 0, 'no error reported');
    Assert.IsTrue(HasGamma(Parsed.Root), 'the method behind the defect is lost');
  finally
    Parsed.Free;
  end;
end;

function TTreeRuleTests.Rules(const ALines: array of string): string;
begin
  var Parsed := Parse(ALines);
  try
    Assert.AreEqual(0, Integer(Parsed.Source.Diagnostics.Count), 'syntax error');
    Result := '';
    for var Problem in CheckTree(Parsed.Root) do
      Result := Trim(Result + ' ' + Problem.Rule);
  finally
    Parsed.Free;
  end;
end;

procedure TRecoveryTests.MissingEndOfMethod;
begin
  Recovers(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'begin',
     '  Gamma;', 'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']);
end;

procedure TRecoveryTests.MissingEndOfInnerBlock;
begin
  Recovers(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'begin',
     '  if AValue = 0 then', '  begin', '    Gamma;', 'end;', 'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']);
end;

procedure TRecoveryTests.TryWithoutEnd;
begin
  Recovers(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'begin', '  try',
     '    Gamma;', '  finally', '    Gamma;', 'end;', 'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']);
end;

procedure TRecoveryTests.EndTooMany;
begin
  Recovers(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'begin',
     '  Gamma;', '  end;', 'end;', 'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']);
end;

procedure TRecoveryTests.AsmWithoutEnd;
begin
  Recovers(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'asm', '  NOP',
     'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']);
end;

procedure TRecoveryTests.HeadingWithoutBody;
begin
  Recovers(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);',
     'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']);
end;

procedure TRecoveryTests.HalfTypedHeading;
begin
  Recovers(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.', 'procedure TFoo.Gamma;', 'begin', 'end;',
     'end.']);
end;

procedure TRecoveryTests.UnterminatedString;
begin
  Recovers(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'begin',
     '  Gamma(''abc);', 'end;', 'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']);
end;

procedure TRecoveryTests.DoubleQuotes;
begin
  Recovers(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'begin',
     '  Gamma("abc");', 'end;', 'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']);
end;

procedure TRecoveryTests.ComparisonAsStatement;
begin
  Recovers(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'begin',
     '  AValue = 5;', 'end;', 'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']);
end;

procedure TTreeRuleTests.ParameterType;
begin
  Assert.AreEqual('declaration-mismatch', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: string);', 'begin', 'end;',
     'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']));
end;

procedure TTreeRuleTests.ParameterName;
begin
  Assert.AreEqual('declaration-mismatch', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(Value: Integer);', 'begin', 'end;',
     'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']));
end;

procedure TTreeRuleTests.ModifierAdded;
begin
  Assert.AreEqual('declaration-mismatch', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(var AValue: Integer);', 'begin',
     'end;', 'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']));
end;

procedure TTreeRuleTests.MissingBody;
begin
  Assert.AreEqual('missing-implementation', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']));
end;

procedure TTreeRuleTests.UndeclaredBody;
begin
  Assert.AreEqual('undeclared-method', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'begin', 'end;',
     'procedure TFoo.Delta;', 'begin', 'end;', 'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']));
end;

procedure TTreeRuleTests.BodyTwice;
begin
  Assert.AreEqual('implemented-twice', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'begin', 'end;',
     'procedure TFoo.Beta(AValue: Integer);', 'begin', 'end;', 'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']));
end;

procedure TTreeRuleTests.DeclaredTwice;
begin
  Assert.AreEqual('declared-twice', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '    procedure Gamma;', '  end;', 'implementation',
     'procedure TFoo.Beta(AValue: Integer);', 'begin', 'end;', 'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']));
end;

procedure TTreeRuleTests.OverloadMissing;
begin
  Assert.AreEqual('overload-missing', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '    procedure Gamma(A: Integer);', '  end;', 'implementation',
     'procedure TFoo.Beta(AValue: Integer);', 'begin', 'end;', 'procedure TFoo.Gamma(A: Integer);', 'begin', 'end;',
     'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']));
end;

procedure TTreeRuleTests.LocalTwice;
begin
  Assert.AreEqual('declared-twice', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'var',
     '  AValue: Integer;', 'begin', 'end;', 'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']));
end;

procedure TTreeRuleTests.BreakOutsideLoop;
begin
  Assert.AreEqual('outside-loop', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'begin',
     '  Break;', 'end;', 'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']));
end;

procedure TTreeRuleTests.ExitWithValue;
begin
  Assert.AreEqual('exit-value', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'begin',
     '  Exit(1);', 'end;', 'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']));
end;

procedure TTreeRuleTests.LoopVariableAssigned;
begin
  Assert.AreEqual('loop-variable-assigned', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'var',
     '  I: Integer;', 'begin', '  for I := 0 to 1 do', '    I := 1;', 'end;', 'procedure TFoo.Gamma;', 'begin',
     'end;', 'end.']));
end;

procedure TTreeRuleTests.ConstantAssigned;
begin
  Assert.AreEqual('constant-assigned', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'const',
     '  Max = 1;', 'begin', '  Max := 2;', 'end;', 'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']));
end;

procedure TTreeRuleTests.DuplicateCaseLabel;
begin
  Assert.AreEqual('duplicate-case-label', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'begin',
     '  case AValue of', '    1: Gamma;', '    1: Gamma;', '  end;', 'end;', 'procedure TFoo.Gamma;', 'begin',
     'end;', 'end.']));
end;

procedure TTreeRuleTests.ShortImplementation;
begin
  Assert.AreEqual('', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta;', 'begin', 'end;',
     'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']));
end;

procedure TTreeRuleTests.QualifiedAndAliasType;
begin
  Assert.AreEqual('', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: System.LongInt);', 'begin',
     'end;', 'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']));
end;

procedure TTreeRuleTests.AnonymousMethods;
begin
  Assert.AreEqual('', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'var',
     '  P: TProc;', 'begin', '  P := procedure', '    begin', '    end;', 'end;', 'procedure TFoo.Gamma;', 'begin',
     'end;', 'end.']));
end;

procedure TTreeRuleTests.TextBlock;
begin
  Assert.AreEqual('', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'var',
     '  S: string;', 'begin', '  S := ''''''', '    it''s text', '    '''''';', 'end;', 'procedure TFoo.Gamma;',
     'begin', 'end;', 'end.']));
end;

procedure TTreeRuleTests.BreakInLoop;
begin
  Assert.AreEqual('', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'begin',
     '  while AValue > 0 do', '    Break;', 'end;', 'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']));
end;

procedure TTreeRuleTests.OverridingOverloads;
begin
  Assert.AreEqual('', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '    procedure Put(A: Integer); override;', '    procedure Put(A: string); override;',
     '  end;', 'implementation', 'procedure TFoo.Beta(AValue: Integer);', 'begin', 'end;',
     'procedure TFoo.Put(A: Integer);', 'begin', 'end;', 'procedure TFoo.Put(A: string);', 'begin', 'end;',
     'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']));
end;

procedure TTreeRuleTests.OperatorBesideClassMethod;
begin
  Assert.AreEqual('', Rules(
    ['unit Sample;', 'interface', 'type', '  TFoo = class', '    procedure Beta(AValue: Integer);',
     '    procedure Gamma;', '  end;', 'type', '  TSpan = record',
     '    class function Add(A: Integer): TSpan; overload; static;',
     '    class operator Add(const L, R: TSpan): TSpan;', '  end;', 'implementation',
     'procedure TFoo.Beta(AValue: Integer);', 'begin', 'end;', 'class function TSpan.Add(A: Integer): TSpan;',
     'begin', 'end;', 'class operator TSpan.Add(const L, R: TSpan): TSpan;', 'begin', 'end;',
     'procedure TFoo.Gamma;', 'begin', 'end;', 'end.']));
end;

initialization
  TDUnitX.RegisterTestFixture(TRecoveryTests);
  TDUnitX.RegisterTestFixture(TTreeRuleTests);

end.
