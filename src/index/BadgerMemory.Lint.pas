{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Rules for mistakes the compiler accepts, or reports only indirectly: unprotected objects, pointers cast to
// 32 bit, swallowed exceptions, names that do not exist in the run-time library and similar.
unit BadgerMemory.Lint;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections, System.Generics.Defaults, BadgerMemory.Model,
  BadgerMemory.Workspace;

type
  TSeverity = (svError, svWarning, svInfo);

  TFinding = record
    FileName: string;
    Line, Col, Len: Integer;
    Severity: TSeverity;
    Rule, Message: string;
  end;

const
  SeverityNames: array[TSeverity] of string = ('error', 'warning', 'info');

// Syntax errors and rule findings of one file, in source order.
function LintFile(AWorkspace: TWorkspace; const AFile: string; ARules: Boolean = True): TArray<TFinding>;

implementation

uses
  System.StrUtils, BadgerMemory.Ast, BadgerMemory.Lexer, BadgerMemory.Preprocessor, BadgerMemory.Resolver,
  BadgerMemory.Dfm, BadgerMemory.Forms,
  BadgerMemory.Diagnose, BadgerMemory.TreeRules, BadgerMemory.BugRules;

type
  TLinter = class
  private
    FModel: TUnitModel;
    FFindings: TList<TFinding>;
    // Symbols of the names at their positions, from one walk of the resolver.
    FSymbols: TDictionary<Int64, TSymbol>;
    FResolver: TResolver;
    // Variables set to nil in the current routine so far; releasing them is safe although created in a try.
    FNilled: TDictionary<string, Boolean>;
    function HasComment(AFirst, ALast, AFile: Integer): Boolean;
    procedure Add(ANode: TNode; ASeverity: TSeverity; const ARule, AMessage: string; ALength: Integer = 0);
    function SymbolAt(ANode: TNode): TSymbol;
    procedure Visit(ANode: TNode);
    procedure Block(ANode: TNode);
    procedure CheckCast(ANode: TNode);
    procedure CheckKnownNames(ANode: TNode);
    procedure CheckNestedFor(ANode: TNode; AVariables: TList<string>);
    procedure CheckTry(ANode: TNode);
    procedure CheckRoutine(ANode: TNode);
    procedure CheckText(const AText: string);
  public
    constructor Create(AModel: TUnitModel; AFindings: TList<TFinding>);
    destructor Destroy; override;
  end;

function Position(ALine, ACol: Integer): Int64;
begin
  Result := Int64(ALine) * 100000 + ACol;
end;

constructor TLinter.Create(AModel: TUnitModel; AFindings: TList<TFinding>);
begin
  inherited Create;
  FModel := AModel;
  FFindings := AFindings;
  FSymbols := TDictionary<Int64, TSymbol>.Create;
  FNilled := TDictionary<string, Boolean>.Create;
end;

function TLinter.HasComment(AFirst, ALast, AFile: Integer): Boolean;
var
  Comment: TComment;
begin
  for Comment in FModel.Parsed.Source.Comments do
    if (Comment.FileIndex = AFile) and (Comment.Line >= AFirst) and (Comment.Line <= ALast) then
      Exit(True);
  Result := False;
end;

destructor TLinter.Destroy;
begin
  FNilled.Free;
  FSymbols.Free;
  inherited;
end;

procedure TLinter.Add(ANode: TNode; ASeverity: TSeverity; const ARule, AMessage: string; ALength: Integer);
var
  Finding: TFinding;
begin
  Finding.FileName := FModel.FileOf(ANode.FileIndex);
  Finding.Line := ANode.Line;
  Finding.Col := ANode.Col;
  Finding.Len := ALength;
  if Finding.Len <= 0 then
    Finding.Len := Length(ANode.Name);
  if Finding.Len <= 0 then
    Finding.Len := 1;
  Finding.Severity := ASeverity;
  Finding.Rule := ARule;
  Finding.Message := AMessage;
  FFindings.Add(Finding);
end;

function TLinter.SymbolAt(ANode: TNode): TSymbol;
begin
  if (ANode.FileIndex <> 0) or not FSymbols.TryGetValue(Position(ANode.Line, ANode.Col), Result) then
    Result := nil;
end;

// The expression as a chain of names, without arguments and indexes.
function Chain(ANode: TNode): string;
begin
  if ANode = nil then
    Exit('');
  case ANode.Kind of
    nkIdentifier:
      Result := ANode.Name;
    nkMember:
      Result := Chain(ANode[0]) + '.' + ANode.Name;
    nkParen:
      Result := Chain(ANode[0]);
  else
    Result := '';
  end;
end;

// "X := TSomething.Create(...)": the name of X, else empty.
function ConstructedVariable(AStatement: TNode): string;
var
  Value: TNode;
begin
  Result := '';
  if (AStatement.Kind = nkAssign) and (AStatement[0].Kind = nkIdentifier) then
  begin
    Value := AStatement[1];
    if Value.Kind = nkCall then
      Value := Value[0];
    if (Value.Kind = nkMember) and StartsText('Create', Value.Name) then
      Result := AStatement[0].Name;
  end
  else if (AStatement.Kind = nkInlineVar) and (AStatement.Count > 1) then
  begin
    Value := AStatement[AStatement.Count - 1];
    if Value.Kind = nkCall then
      Value := Value[0];
    if (Value.Kind = nkMember) and StartsText('Create', Value.Name) then
      Result := AStatement[0].Name;
  end;
end;

// "X.Free", "FreeAndNil(X)" or "X.Destroy".
function IsRelease(AStatement: TNode; const AName: string): Boolean;
var
  Value: TNode;
begin
  Result := False;
  if (AStatement.Kind <> nkExpressionStatement) or (AStatement.Count = 0) then
    Exit;
  Value := AStatement[0];
  if (Value.Kind = nkCall) and SameText(Chain(Value[0]), 'FreeAndNil') and (Value.Count > 1) then
    Exit(SameText(Chain(Value[1]), AName));
  if Value.Kind = nkCall then
    Value := Value[0];
  Result := SameText(Chain(Value), AName + '.Free') or SameText(Chain(Value), AName + '.Destroy');
end;

// The object of a call statement "X.BeginUpdate"; "Self" for a call without one, else empty.
function UpdatedObject(AStatement: TNode; const AMethod: string): string;
var
  Value: TNode;
begin
  Result := '';
  if (AStatement.Kind <> nkExpressionStatement) or (AStatement.Count = 0) then
    Exit;
  Value := AStatement[0];
  if Value.Kind = nkCall then
    Value := Value[0];
  if (Value.Kind = nkMember) and SameText(Value.Name, AMethod) then
    Result := Chain(Value[0])
  else if (Value.Kind = nkIdentifier) and SameText(Value.Name, AMethod) then
    Result := 'Self';
end;

// Rules over the statements of one block.
procedure TLinter.Block(ANode: TNode);
var
  I, J: Integer;
  Name: string;
  Statement: TNode;
begin
  for I := 0 to ANode.Count - 1 do
  begin
    Statement := ANode[I];
    Name := ConstructedVariable(Statement);
    if Name <> '' then
      // A release in the same block that no "try" protects.
      for J := I + 1 to ANode.Count - 1 do
      begin
        if ANode[J].Kind = nkTry then
          Break;
        if IsRelease(ANode[J], Name) then
        begin
          if J > I + 1 then
            Add(Statement[0], svWarning, 'leak-without-finally',
              Format('"%s" is released without try..finally; an exception in between leaks it', [Name]), Length(Name));
          Break;
        end;
      end;
    // Like a release: an "EndUpdate" of the same object later in the block that no "try" protects. A lone
    // "BeginUpdate" is paired elsewhere.
    var Updated := UpdatedObject(Statement, 'BeginUpdate');
    if Updated <> '' then
      for J := I + 1 to ANode.Count - 1 do
      begin
        if ANode[J].Kind = nkTry then
          Break;
        if SameText(UpdatedObject(ANode[J], 'EndUpdate'), Updated) then
        begin
          if J > I + 1 then
            Add(Statement[0], svWarning, 'update-without-finally',
              'EndUpdate is called without try..finally; an exception in between leaves the update open');
          Break;
        end;
      end;
  end;
end;

procedure TLinter.CheckTry(ANode: TNode);
var
  Body, Part, Handler: TNode;
  I, J: Integer;
  Name: string;
begin
  Body := ANode[0];
  Part := ANode.Find(nkFinally);
  if Part <> nil then
  begin
    if Part.Count = 0 then
      Add(Part, svInfo, 'empty-finally', 'The finally block is empty', 7);
    // "try X := TFoo.Create ... finally X.Free": a failing constructor leaves X undefined.
    for I := 0 to Body.Count - 1 do
    begin
      // "X.Free; X := nil; X := TFoo.Create" is safe as well.
      if (Body[I].Kind = nkAssign) and (Body[I].Count = 2) and (Body[I][1].Kind = nkNil) and
        (Body[I][0].Kind = nkIdentifier) then
        FNilled.AddOrSetValue(LowerCase(Body[I][0].Name), True);
      Name := ConstructedVariable(Body[I]);
      if (Name <> '') and not FNilled.ContainsKey(LowerCase(Name)) then
        for J := 0 to Part.Count - 1 do
          if IsRelease(Part[J], Name) then
            Add(Body[I][0], svWarning, 'create-inside-try',
              Format('"%s" is created inside the try whose finally releases it; create it in front of the try', [Name]),
              Length(Name));
    end;
  end;
  Part := ANode.Find(nkExcept);
  if Part = nil then
    Exit;
  // A comment that says why nothing is done makes the intention clear.
  if HasComment(Part.StartLine, ANode.EndLine, Part.FileIndex) then
    Exit;
  if Part.Count = 0 then
    Add(Part, svWarning, 'swallowed-exception', 'The except block is empty and hides every error', 6);
  for I := 0 to Part.Count - 1 do
  begin
    Handler := Part[I];
    if (Handler.Kind = nkHandler) and (Handler.Count >= 1) and SameText(Handler[0].Name, 'Exception') and
      ((Handler.Count = 1) or (Handler[1].Kind = nkBlock) and (Handler[1].Count = 0)) then
      Add(Handler, svWarning, 'swallowed-exception', 'Every exception is caught and ignored', 2);
  end;
end;

// Integer(Pointer(...)), Integer(Self), Integer(@X) and Integer(Control.Handle) lose half of the address on Win64.
procedure TLinter.CheckCast(ANode: TNode);
var
  Name, Detail: string;
  Argument: TNode;
  Symbol: TSymbol;
  Value: TVal;
begin
  if (ANode.Kind <> nkCall) or (ANode.Count <> 2) or (ANode[0].Kind <> nkIdentifier) then
    Exit;
  Name := LowerCase(ANode[0].Name);
  if not MatchStr(Name, ['integer', 'cardinal', 'longint', 'longword', 'dword']) then
    Exit;
  Argument := ANode[1];
  Detail := '';
  if Argument.Kind = nkAddressOf then
    Detail := 'an address'
  else if (Argument.Kind = nkIdentifier) and SameText(Argument.Name, 'Self') then
    Detail := 'an object reference'

  else if (Argument.Kind = nkCall) and (Argument[0].Kind = nkIdentifier) and SameText(Argument[0].Name, 'Pointer') then
    Detail := 'a pointer'
  else if Argument.Kind = nkIdentifier then
  begin
    Symbol := SymbolAt(Argument);
    if (Symbol <> nil) and (Symbol.Kind in [skVar, skLocal, skParam, skField, skProperty]) then
    begin
      Value := FResolver.TypeOfSymbol(Symbol, nil);
      // A NativeInt is often a size or an offset, so only pointer types count.
      if (Value <> nil) and ((Value.Kind = vtPointer) or (Value.Kind = vtBuiltin) and MatchText(Value.Name,
        ['Pointer', 'PChar', 'PAnsiChar', 'PWideChar', 'PByte'])) then
        Detail := 'a pointer'
      else if (Value <> nil) and (Value.Kind = vtInstance) and (Value.Symbol <> nil) and
        (Value.Symbol.Kind in [skClass, skInterface]) then
        Detail := 'an object reference';
    end;
  end;
  if Detail <> '' then
    Add(ANode[0], svWarning, 'pointer-truncation',
      Format('%s(...) of %s loses bits on 64 bit; use NativeInt or NativeUInt', [ANode[0].Name, Detail]));
end;

// Names that are often written from memory of other languages.
procedure TLinter.CheckKnownNames(ANode: TNode);
const
  Wrong: array[0..6, 0..1] of string = (
    ('TStringComparer.OrdinalIgnoreCase', 'TIStringComparer.Ordinal compares without case'),
    ('TIStringComparer.OrdinalIgnoreCase', 'the class is TIStringComparer.Ordinal'),
    ('TGUID.Empty', 'TGUID.Empty is declared in System.SysUtils; add it to the uses clause'),
    ('TGUID.FromString', 'use TGUID.Create(S) or StringToGUID(S)'),
    ('TObjectOrderedDictionary', 'the type does not exist'),
    ('TStringList.OrdinalIgnoreCase', 'there is no such member'),
    ('TTimeSpan.FromSeconds.TotalTicks', 'use TTimeSpan.FromSeconds(x).Ticks'));
var
  Text: string;
  I: Integer;
begin
  Text := Chain(ANode);
  if Text = '' then
    Exit;
  for I := 0 to High(Wrong) do
    if SameText(Text, Wrong[I, 0]) and (SymbolAt(ANode) = nil) then
      Add(ANode, svError, 'unknown-rtl-name', Format('%s: %s', [Wrong[I, 0], Wrong[I, 1]]));
end;

procedure TLinter.CheckNestedFor(ANode: TNode; AVariables: TList<string>);
var
  I: Integer;
  Name: string;
begin
  Name := '';
  if (ANode.Kind in [nkFor, nkForIn]) and (ANode.Count > 0) then
  begin
    if ANode[0].Kind = nkIdentifier then
      Name := LowerCase(ANode[0].Name)
    else if (ANode[0].Kind = nkInlineVar) and (ANode[0].Count > 0) then
      Name := LowerCase(ANode[0][0].Name);
    if (Name <> '') and AVariables.Contains(Name) then
      Add(ANode[0], svError, 'nested-loop-variable',
        Format('The loop variable "%s" is already used by an outer loop', [Name]), Length(Name));
    AVariables.Add(Name);
  end;
  for I := 0 to ANode.Count - 1 do
    CheckNestedFor(ANode[I], AVariables);
  if ANode.Kind in [nkFor, nkForIn] then
    AVariables.Delete(AVariables.Count - 1);
end;

procedure TLinter.CheckRoutine(ANode: TNode);

  function CallsInherited(ANode: TNode): Boolean;
  var
    I: Integer;
  begin
    if ANode.Kind = nkInherited then
      Exit(True);
    for I := 0 to ANode.Count - 1 do
      if CallsInherited(ANode[I]) then
        Exit(True);
    Result := False;
  end;

var
  Variables: TList<string>;
begin
  if ANode.HasDirective('destructor') and not ANode.HasDirective('class') and
    ANode.Name.EndsWith('.Destroy', True) and ANode.Has(nkBlock) and
    not CallsInherited(ANode) then
    Add(ANode, svWarning, 'destructor-without-inherited', 'The destructor does not call inherited', 7);
  Variables := TList<string>.Create;
  try
    if ANode.Find(nkBlock) <> nil then
      CheckNestedFor(ANode.Find(nkBlock), Variables);
  finally
    Variables.Free;
  end;
end;

procedure TLinter.Visit(ANode: TNode);
var
  I: Integer;
begin
  case ANode.Kind of
    nkBlock, nkFinally, nkInitialization, nkElse:
      Block(ANode);
    nkTry:
      CheckTry(ANode);
    nkAssign:
      if (ANode.Count = 2) and (ANode[1].Kind = nkNil) and (ANode[0].Kind = nkIdentifier) then
        FNilled.AddOrSetValue(LowerCase(ANode[0].Name), True);
    nkInlineVar:
      if (ANode.Count > 1) and (ANode[ANode.Count - 1].Kind = nkNil) then
        FNilled.AddOrSetValue(LowerCase(ANode[0].Name), True);
    nkWith:
      Add(ANode, svInfo, 'with-statement', '"with" hides which object a name belongs to', 4);
    nkCall:
      CheckCast(ANode);
    nkMember, nkIdentifier, nkTypeName:
      CheckKnownNames(ANode);
    nkRoutine:
      begin
        FNilled.Clear;
        CheckRoutine(ANode);
      end;
    nkClassType:
      for I := 0 to ANode.Count - 1 do
        if (ANode[I].Kind = nkRoutine) and ANode[I].HasDirective('destructor') and
          not ANode[I].HasDirective('class') and
          SameText(ANode[I].Name, 'Destroy') and not ANode[I].HasDirective('override') then
          Add(ANode[I], svWarning, 'destructor-without-override',
            '"Destroy" without "override" is not called by Free');
  end;
  for I := 0 to ANode.Count - 1 do
    Visit(ANode[I]);
end;

procedure TLinter.CheckText(const AText: string);
var
  Lexer: TLexer;
  Token: TToken;
  Finding: TFinding;
  Position_, Crlf, Lf, I: Integer;
begin
  Finding := Default(TFinding);
  Finding.FileName := FModel.FileName;
  Lexer := TLexer.Create(AText, 0);
  try
    repeat
      Token := Lexer.Next;
      // "{ ... {$X} ... }": the comment ends at the first "}".
      if (Token.Kind = tkComment) and Token.Text.StartsWith('{') then
      begin
        Position_ := Token.Text.IndexOf('{$', 1);
        if Position_ > 0 then
        begin
          Finding.Line := Token.Line;
          Finding.Col := Token.Col;
          Finding.Len := 1;
          Finding.Severity := svWarning;
          Finding.Rule := 'directive-in-comment';
          Finding.Message := 'A brace comment holds "{$"; it ends at the first "}"';
          FFindings.Add(Finding);
        end;
      end;
    until Token.Kind = tkEof;
  finally
    Lexer.Free;
  end;
  Crlf := 0;
  Lf := 0;
  for I := 1 to Length(AText) do
    if AText[I] = #10 then
      if (I > 1) and (AText[I - 1] = #13) then
        Inc(Crlf)
      else
        Inc(Lf);
  if (Crlf > 0) and (Lf > 0) then
  begin
    Finding.Line := 1;
    Finding.Col := 1;
    Finding.Len := 1;
    Finding.Severity := svInfo;
    Finding.Rule := 'mixed-line-endings';
    Finding.Message := Format('The file mixes CRLF (%d) and LF (%d) line ends', [Crlf, Lf]);
    FFindings.Add(Finding);
  end;
end;

// Findings of a form file. Asked for the unit, they are placed at the class of the form.
function LintForm(AWorkspace: TWorkspace; const AFile: string): TArray<TFinding>;
var
  Resolver: TResolver;
  Analysis: TFormAnalysis;
  Finding: TFinding;
  Form: string;
begin
  Result := nil;
  if IsFormFile(AFile) then
    Form := AFile
  else
    Form := FormFileOf(AFile);
  if Form = '' then
    Exit;
  Resolver := TResolver.Create(AWorkspace);
  try
    Analysis := AnalyzeForm(AWorkspace, Resolver, Form);
    for var Item in Analysis.Problems do
    begin
      Finding.FileName := AFile;
      Finding.Line := Item.Line;
      Finding.Col := Item.Col;
      Finding.Len := Item.Len;
      if Item.Warning then
        Finding.Severity := svWarning
      else
        Finding.Severity := svError;
      Finding.Rule := 'form';
      Finding.Message := Item.Message;
      if Form <> AFile then
      begin
        if Analysis.ClassSymbol = nil then
          Continue;
        Finding.Line := Analysis.ClassSymbol.Line;
        Finding.Col := Analysis.ClassSymbol.Col;
        Finding.Len := Length(Analysis.ClassSymbol.Name);
        Finding.Message := Format('%s(%d): %s', [ExtractFileName(Form), Item.Line, Item.Message]);
      end;
      Result := Result + [Finding];
    end;
  finally
    Resolver.Free;
  end;
end;

function LintFile(AWorkspace: TWorkspace; const AFile: string; ARules: Boolean): TArray<TFinding>;
var
  Model: TUnitModel;
  Findings: TList<TFinding>;
  Linter: TLinter;
  Resolver: TResolver;
  Item: TDiagnostic;
  Finding: TFinding;
begin
  Result := nil;
  if IsFormFile(AFile) then
    Exit(LintForm(AWorkspace, AFile));
  Model := AWorkspace.ModelWithTree(AFile);
  if Model = nil then
    Exit;
  Findings := TList<TFinding>.Create;
  Linter := TLinter.Create(Model, Findings);
  Resolver := TResolver.Create(AWorkspace);
  try
    for Item in Model.Parsed.Source.Diagnostics do
    begin
      Finding.FileName := Item.FileName;
      Finding.Line := Item.Line;
      Finding.Col := Item.Col;
      Finding.Len := 1;
      if Item.Message.StartsWith('include file not found') then
        Finding.Severity := svWarning
      else
        Finding.Severity := svError;
      Finding.Rule := 'syntax';
      Finding.Message := Item.Message;
      Findings.Add(Finding);
    end;
    var Missing := UnknownUnit(AWorkspace, AFile);
    if Missing <> '' then
    begin
      Finding.FileName := AFile;
      Finding.Line := 1;
      Finding.Col := 1;
      Finding.Len := 1;
      Finding.Severity := svInfo;
      Finding.Rule := 'not-checked';
      Finding.Message := Format('unit ''%s'' was not found, names and types of this file are not checked', [Missing]);
      Findings.Add(Finding);
    end;
    // What the compiler would reject; this runs while typing as well.
    for var Problem in Diagnose(AWorkspace, AFile) do
    begin
      Finding.FileName := AFile;
      Finding.Line := Problem.Line;
      Finding.Col := Problem.Col;
      Finding.Len := Problem.Len;
      Finding.Severity := svError;
      Finding.Rule := Problem.Rule;
      Finding.Message := Problem.Message;
      Findings.Add(Finding);
    end;
    // Against a broken tree every method behind the defect would be reported.
    if Model.Parsed.Source.Diagnostics.Count = 0 then
      for var Problem in CheckTree(Model.Parsed.Root) do
      begin
        Finding.FileName := AFile;
        Finding.Line := Problem.Line;
        Finding.Col := Problem.Col;
        Finding.Len := Problem.Len;
        if Problem.Sure then
          Finding.Severity := svError
        else
          Finding.Severity := svWarning;
        Finding.Rule := Problem.Rule;
        Finding.Message := Problem.Message;
        Findings.Add(Finding);
      end;
    if ARules then
    begin
      Findings.AddRange(LintForm(AWorkspace, AFile));
      Resolver.Walk(Model,
        procedure(const AOccurrence: TOccurrence)
        begin
          if AOccurrence.FileIndex = 0 then
            Linter.FSymbols.AddOrSetValue(Position(AOccurrence.Line, AOccurrence.Col), AOccurrence.Symbol);
        end);
      Linter.FResolver := Resolver;
      Linter.Visit(Model.Parsed.Root);
      CheckBugs(Model.Parsed.Root, Resolver,
        function(ANode: TNode): TSymbol
        begin
          Result := Linter.SymbolAt(ANode);
        end,
        procedure(ANode: TNode; const ARule, AMessage: string)
        begin
          Linter.Add(ANode, svWarning, ARule, AMessage);
        end);
      Linter.CheckText(AWorkspace.TextOf(AFile));
    end;
    // A name the rules explain is not reported a second time.
    for var I := Findings.Count - 1 downto 0 do
      if Findings[I].Rule = 'undeclared-identifier' then
        for var Other in Findings do
          if (Other.Rule = 'unknown-rtl-name') and (Other.Line = Findings[I].Line) then
          begin
            Findings.Delete(I);
            Break;
          end;
    Findings.Sort(TComparer<TFinding>.Construct(
      function(const ALeft, ARight: TFinding): Integer
      begin
        Result := ALeft.Line - ARight.Line;
        if Result = 0 then
          Result := ALeft.Col - ARight.Col;
      end));
    Result := Findings.ToArray;
  finally
    Resolver.Free;
    Linter.Free;
    Findings.Free;
  end;
end;

end.
