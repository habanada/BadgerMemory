{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Recursive descent parser for Delphi (up to the syntax of Delphi 13) and FreePascal. It builds the tree of
// BadgerMemory.Ast and goes on after an error, so an unfinished file still yields its declarations.
unit BadgerMemory.Parser;

interface

uses
  System.SysUtils, System.Generics.Collections, BadgerMemory.Lexer, BadgerMemory.Preprocessor, BadgerMemory.Ast;

type
  TParseResult = class
  private
    FSource: TPreprocessed;
    FRoot: TNode;
  public
    destructor Destroy; override;
    property Source: TPreprocessed read FSource;
    property Root: TNode read FRoot;
  end;

// The caller owns the result.
function ParseSource(const ASource, AFileName: string; AProfile: TProfile): TParseResult;
// A single expression, as typed at a call or in front of a ".". Nil if it is none.
function ParseExpressionText(const AText: string): TParseResult;

implementation

uses
  System.StrUtils;

type
  EParseError = class(Exception);

  TRoutineContext = (rcInterface, rcImplementation, rcClass);

  TParser = class
  private
    FSource: TPreprocessed;
    FTokens: TList<TToken>;
    FPos: Integer;
    FFpc: Boolean;
    FDepth: Integer;
    // The routine whose body is read, and the place of the last message.
    FRoutine: string;
    FReported: string;
    // Tokens
    function Cur: TToken; inline;
    function Peek(AOffset: Integer = 1): TToken;
    function Kw(AKeyword: TKeyword): Boolean; inline;
    function Sym(const ASymbol: string): Boolean; inline;
    function Word(const AWord: string): Boolean; inline;
    function IsName(AOffset: Integer = 0): Boolean;
    function AtRoutineHeading: Boolean;
    function Unclosed(const AExpected: string): string;
    procedure Next; inline;
    function Accept(AKeyword: TKeyword): Boolean;
    function AcceptSym(const ASymbol: string): Boolean;
    function AcceptWord(const AWord: string): Boolean;
    procedure Expect(AKeyword: TKeyword; const AWhat: string);
    procedure ExpectSym(const ASymbol: string);
    procedure Fail(const AMessage: string);
    procedure Report(const AMessage: string);
    // Nodes
    function Start(AKind: TNodeKind; const AName: string = ''): TNode;
    function Finish(ANode: TNode): TNode;
    function StartAt(AKind: TNodeKind; ABase: TNode; const AName: string = ''): TNode;
    // Names
    function ReadIdentifier: string;
    function ReadMemberName: string;
    function ReadDeclaredName: string;
    function ReadDottedName: string;
    // Units
    procedure ParseUnit(ARoot: TNode);
    procedure ParseProgram(ARoot: TNode);
    procedure ParsePackage(ARoot: TNode);
    function ParseUses: TNode;
    // Declarations
    procedure ParseDeclarations(AParent: TNode; AContext: TRoutineContext);
    function ParseDeclaration(AParent: TNode; AContext: TRoutineContext): Boolean;
    procedure JoinControlCharacters;
    function IsOperatorHeading: Boolean;
    procedure ParseTypeSection(AParent: TNode);
    procedure ParseTypeDecl(AParent: TNode);
    procedure ParseConstSection(AParent: TNode; AKind: TNodeKind);
    procedure ParseVarSection(AParent: TNode; AKind: TNodeKind);
    procedure ParseVariables(AParent: TNode; AKind: TNodeKind);
    procedure ParseAttributes(AParent: TNode);
    procedure ParseHints(ANode: TNode);
    // AClass: the word "class" in front of the heading belongs to it.
    procedure ParseRoutine(AParent: TNode; AContext: TRoutineContext; AClass: Boolean = False);
    procedure ParseParameters(AParent: TNode; const AClose: string);
    function ParseDirectives(ARoutine: TNode): Boolean;
    function IsDirectiveStart: Boolean;
    procedure ParseBody(ARoutine: TNode);
    // Types
    function ParseType: TNode;
    function ParseNamedType: TNode;
    function ParseStructured(AKind: TNodeKind): TNode;
    procedure ParseMembers(AType: TNode);
    procedure SkipExternal;
    procedure ParseField(AType: TNode);
    procedure ParseProperty(AType: TNode; AClassProperty: Boolean);
    procedure ParseVariantPart(AType: TNode);
    function ParseProcType: TNode;
    procedure ParseGenericParams(AParent: TNode);
    procedure ParseGenericArguments(AParent: TNode);
    procedure ExpectGenericClose;
    // Statements
    function ParseBlock: TNode;
    procedure ParseStatements(AParent: TNode);
    function ParseStatement: TNode;
    function ParseSubStatement: TNode;
    function ParseInlineVar(AKind: TNodeKind): TNode;
    function ParseAsm: TNode;
    function ParseCase: TNode;
    function ParseFor: TNode;
    function ParseTry: TNode;
    // Expressions
    function ParseExpression: TNode;
    function ParseSimple: TNode;
    function ParseTerm: TNode;
    function ParseFactor: TNode;
    function ParsePrimary: TNode;
    function ParsePostfix(ABase: TNode): TNode;
    function ParseArgument: TNode;
    function ParseConstValue: TNode;
    function ParseAnonymousMethod: TNode;
    function TryGeneric(ABase: TNode): TNode;
    function Binary(ALeft: TNode; const AOperator: string; ARight: TNode): TNode;
  public
    constructor Create(ASource: TPreprocessed);
    function Run: TNode;
    function RunExpression: TNode;
  end;

destructor TParseResult.Destroy;
begin
  FRoot.Free;
  FSource.Free;
  inherited;
end;

const
  MaxDepth = 800;

  Directives: array[0..29] of string = ('overload', 'override', 'virtual', 'abstract', 'dynamic', 'reintroduce',
    'static', 'inline', 'stdcall', 'cdecl', 'register', 'pascal', 'safecall', 'winapi', 'export', 'far', 'near',
    'assembler', 'forward', 'external', 'message', 'dispid', 'deprecated', 'platform', 'experimental', 'library',
    'varargs', 'final', 'unsafe', 'local');
  FpcDirectives: array[0..23] of string = ('internconst', 'unimplemented', 'nostackframe', 'compilerproc', 'iocheck', 'saveregisters', 'interrupt',
    'softfloat', 'weakexternal', 'internproc', 'internconst', 'vectorcall', 'ms_abi_default',
    'sysv_abi_default', 'ms_abi_cdecl', 'sysv_abi_cdecl', 'mwpascal', 'noinline', 'hardfloat', 'rtlproc', 'section',
    'syscall', 'implicitexception', 'hunknown');
  CallingConventions: array[0..6] of string = ('stdcall', 'cdecl', 'register', 'pascal', 'safecall', 'winapi',
    'varargs');

constructor TParser.Create(ASource: TPreprocessed);
begin
  inherited Create;
  FSource := ASource;
  FTokens := ASource.Tokens;
  FFpc := ASource.Dialect = dlFpc;
end;

{ Tokens }

function TParser.Cur: TToken;
begin
  Result := FTokens.List[FPos];
end;

function TParser.Peek(AOffset: Integer): TToken;
var
  Index: Integer;
begin
  Index := FPos + AOffset;
  if Index >= FTokens.Count then
    Index := FTokens.Count - 1;
  if Index < 0 then
    Index := 0;
  Result := FTokens.List[Index];
end;

function TParser.Kw(AKeyword: TKeyword): Boolean;
begin
  Result := FTokens.List[FPos].Keyword = AKeyword;
end;

function TParser.Sym(const ASymbol: string): Boolean;
begin
  Result := (FTokens.List[FPos].Kind = tkSymbol) and (FTokens.List[FPos].Text = ASymbol);
end;

function TParser.Word(const AWord: string): Boolean;
begin
  Result := (FTokens.List[FPos].Kind = tkIdentifier) and SameText(FTokens.List[FPos].Text, AWord);
end;

// An identifier that is not a reserved word.
function TParser.IsName(AOffset: Integer): Boolean;
var
  Token: TToken;
begin
  Token := Peek(AOffset);
  Result := (Token.Kind = tkIdentifier) and ((Token.Keyword = kwNone) or (Token.Keyword = kwOut));
end;

// "procedure Name" never stands inside a block or an expression, so meeting it there means that an "end" is
// missing. An anonymous method has no name.
function TParser.AtRoutineHeading: Boolean;
var
  Offset: Integer;
begin
  Offset := 0;
  if Kw(kwClass) then
    Offset := 1;
  Result := ((Peek(Offset).Keyword in [kwProcedure, kwFunction, kwConstructor, kwDestructor]) or
    (Offset = 1) and Peek(1).Is_('operator')) and IsName(Offset + 1);
end;

function TParser.Unclosed(const AExpected: string): string;
begin
  Result := '"' + AExpected + '" expected';
  if AtRoutineHeading and (FRoutine <> '') then
    Result := Result + ' before the next routine, a block of ' + FRoutine + ' is not closed';
end;

procedure TParser.Next;
begin
  if FPos < FTokens.Count - 1 then
    Inc(FPos);
end;

function TParser.Accept(AKeyword: TKeyword): Boolean;
begin
  Result := Kw(AKeyword);
  if Result then
    Next;
end;

function TParser.AcceptSym(const ASymbol: string): Boolean;
begin
  Result := Sym(ASymbol);
  if Result then
    Next;
end;

function TParser.AcceptWord(const AWord: string): Boolean;
begin
  Result := Word(AWord);
  if Result then
    Next;
end;

procedure TParser.Fail(const AMessage: string);
begin
  if Cur.Kind = tkEof then
    raise EParseError.Create(AMessage + ' but the file ends');
  raise EParseError.Create(AMessage + ' but "' + Copy(Cur.Text, 1, 40) + '" found');
end;

procedure TParser.Report(const AMessage: string);
begin
  // Every open level of a broken construct fails at the same token; the first message says it.
  var Place := Format('%d:%d:%d', [Cur.FileIndex, Cur.Line, Cur.Col]);
  if Place = FReported then
    Exit;
  FReported := Place;
  FSource.Report(Cur.FileIndex, Cur.Line, Cur.Col, AMessage);
end;

procedure TParser.Expect(AKeyword: TKeyword; const AWhat: string);
begin
  if not Accept(AKeyword) then
    Fail('"' + AWhat + '" expected');
end;

procedure TParser.ExpectSym(const ASymbol: string);
begin
  if not AcceptSym(ASymbol) then
    Fail('"' + ASymbol + '" expected');
end;

{ Nodes }

function TParser.Start(AKind: TNodeKind; const AName: string): TNode;
var
  Token: TToken;
begin
  Token := Cur;
  Result := TNode.Create(AKind, AName);
  Result.Line := Token.Line;
  Result.Col := Token.Col;
  Result.StartLine := Token.Line;
  Result.StartCol := Token.Col;
  Result.EndLine := Token.EndLine;
  Result.EndCol := Token.EndCol;
  Result.FileIndex := Token.FileIndex;
end;

function TParser.Finish(ANode: TNode): TNode;
var
  Token: TToken;
begin
  Token := Peek(-1);
  if FPos > 0 then
  begin
    ANode.EndLine := Token.EndLine;
    ANode.EndCol := Token.EndCol;
  end;
  Result := ANode;
end;

// A node that begins where ABase begins and takes it as first child; its position is the current token.
function TParser.StartAt(AKind: TNodeKind; ABase: TNode; const AName: string): TNode;
begin
  Result := Start(AKind, AName);
  Result.StartLine := ABase.StartLine;
  Result.StartCol := ABase.StartCol;
  Result.Add(ABase);
end;

{ Names }

function TParser.ReadIdentifier: string;
begin
  if not IsName then
    Fail('identifier expected');
  Result := Cur.Text;
  Next;
end;

// After a "." reserved words are names as well.
function TParser.ReadMemberName: string;
begin
  if Cur.Kind <> tkIdentifier then
    Fail('identifier expected');
  Result := Cur.Text;
  Next;
end;

// The name of a parameter or field. MacPas and some FreePascal targets allow reserved words there.
function TParser.ReadDeclaredName: string;
begin
  if FFpc and (Cur.Kind = tkIdentifier) and ((Peek.Text = ':') or (Peek.Text = ',')) then
    Result := ReadMemberName
  else
    Result := ReadIdentifier;
end;

function TParser.ReadDottedName: string;
begin
  Result := ReadIdentifier;
  while Sym('.') and (Peek.Kind = tkIdentifier) do
  begin
    Next;
    Result := Result + '.' + ReadMemberName;
  end;
end;

{ Units }

function TParser.ParseUses: TNode;
var
  Item: TNode;
begin
  Result := Start(nkUses, LowerCase(Cur.Text));
  Next;
  while IsName do
  begin
    Item := Start(nkUsedUnit);
    Item.Name := ReadDottedName;
    if Accept(kwIn) then
    begin
      if Cur.Kind <> tkString then
        Fail('file name expected');
      Item.Add(Start(nkString, Cur.Text));
      Next;
    end;
    Result.Add(Finish(Item));
    if not AcceptSym(',') then
      Break;
  end;
  if not AcceptSym(';') then
    Report('";" expected after the uses clause');
  Finish(Result);
end;

procedure TParser.ParseUnit(ARoot: TNode);
var
  Section: TNode;
begin
  Next;
  ARoot.Line := Cur.Line;
  ARoot.Col := Cur.Col;
  ARoot.Name := ReadDottedName;
  ParseHints(ARoot);
  ExpectSym(';');
  ParseAttributes(ARoot);
  if Kw(kwInterface) then
  begin
    Section := ARoot.Add(Start(nkInterfaceSection));
    Next;
    if Kw(kwUses) then
      Section.Add(ParseUses);
    ParseDeclarations(Section, rcInterface);
    Finish(Section);
  end;
  if Kw(kwImplementation) then
  begin
    Section := ARoot.Add(Start(nkImplementationSection));
    Next;
    if Kw(kwUses) then
      Section.Add(ParseUses);
    ParseDeclarations(Section, rcImplementation);
    Finish(Section);
  end
  // MacPas units may consist of the interface only.
  else if not (FFpc and Kw(kwEnd)) then
    Report('"implementation" expected');
  if Kw(kwInitialization) then
  begin
    Section := ARoot.Add(Start(nkInitialization));
    Next;
    ParseStatements(Section);
    Finish(Section);
  end
  else if Kw(kwBegin) then
  begin
    Section := ARoot.Add(Start(nkInitialization));
    Next;
    ParseStatements(Section);
    Finish(Section);
  end;
  // FreePascal allows it without an initialization section.
  if Kw(kwFinalization) then
  begin
    Section := ARoot.Add(Start(nkFinalization));
    Next;
    ParseStatements(Section);
    Finish(Section);
  end;
  if not Accept(kwEnd) then
    Report('"end." expected')
  else if not Sym('.') then
    Report('"." expected behind the final "end"');
end;

procedure TParser.ParseProgram(ARoot: TNode);
begin
  Next;
  ARoot.Line := Cur.Line;
  ARoot.Col := Cur.Col;
  ARoot.Name := ReadDottedName;
  if AcceptSym('(') then
  begin
    while (Cur.Kind <> tkEof) and not Sym(')') do
      Next;
    ExpectSym(')');
  end;
  ExpectSym(';');
  if Kw(kwUses) then
    ARoot.Add(ParseUses);
  ParseDeclarations(ARoot, rcImplementation);
  if Kw(kwBegin) or Kw(kwAsm) then
  begin
    if Kw(kwAsm) then
      ARoot.Add(ParseAsm)
    else
      ARoot.Add(ParseBlock);
  end
  else
    // A library may consist of declarations and "end." only.
    Accept(kwEnd);
end;

procedure TParser.ParsePackage(ARoot: TNode);
begin
  Next;
  ARoot.Line := Cur.Line;
  ARoot.Col := Cur.Col;
  ARoot.Name := ReadDottedName;
  ExpectSym(';');
  while Word('requires') or Word('contains') do
    ARoot.Add(ParseUses);
  ParseAttributes(ARoot);
  Accept(kwEnd);
end;

function TParser.Run: TNode;
begin
  Result := TNode.Create(nkFragment);
  Result.StartLine := 1;
  Result.StartCol := 1;
  Result.Line := 1;
  Result.Col := 1;
  try
    if Kw(kwUnit) then
    begin
      Result.Kind := nkUnit;
      ParseUnit(Result);
    end
    else if Kw(kwProgram) or Kw(kwLibrary) then
    begin
      if Kw(kwProgram) then
        Result.Kind := nkProgram
      else
        Result.Kind := nkLibrary;
      ParseProgram(Result);
    end
    else if Word('package') and IsName(1) then
    begin
      Result.Kind := nkPackage;
      ParsePackage(Result);
    end
    else
    begin
      // An include file or a program without heading.
      if Kw(kwUses) then
        Result.Add(ParseUses);
      ParseDeclarations(Result, rcImplementation);
      if Kw(kwBegin) then
        Result.Add(ParseBlock);
    end;
  except
    on E: EParseError do
      Report(E.Message);
  end;
  if Cur.Kind = tkEof then
    Finish(Result)
  else
  begin
    Result.EndLine := FTokens.Last.Line;
    Result.EndCol := FTokens.Last.Col;
  end;
end;

function TParser.RunExpression: TNode;
begin
  try
    Result := ParseExpression;
  except
    on EParseError do
      Exit(nil);
  end;
  if Cur.Kind <> tkEof then
    FreeAndNil(Result);
end;

{ Declarations }

procedure TParser.ParseDeclarations(AParent: TNode; AContext: TRoutineContext);
var
  Before, Depth: Integer;
begin
  while Cur.Kind <> tkEof do
  begin
    Before := FPos;
    // Local declarations of a routine without a block: the next method follows.
    if (AContext = rcImplementation) and (AParent.Kind in [nkRoutine, nkAnonymousMethod]) and AtRoutineHeading and
      (Kw(kwClass) or (Peek(2).Text = '.') or (Peek(2).Text = '<')) then
      Exit;
    // "end" closes nothing here, unless it is the last one of the file.
    if (AContext <> rcClass) and not (AParent.Kind in [nkRoutine, nkAnonymousMethod]) and Kw(kwEnd) and
      (Peek.Text <> '.') and (Peek.Kind <> tkEof) then
    begin
      Report('unexpected "end", no block is open here');
      Next;
      AcceptSym(';');
      Continue;
    end;
    try
      if not ParseDeclaration(AParent, AContext) then
      begin
        // What ends a list of declarations.
        if Kw(kwImplementation) or Kw(kwInitialization) or Kw(kwFinalization) or Kw(kwBegin) or Kw(kwEnd) or
          Kw(kwAsm) then
          Exit;
        Fail('declaration expected');
      end;
    except
      on E: EParseError do
      begin
        Report(E.Message);
        // Go on behind the next ";" or at the next keyword that starts a declaration.
        Depth := 0;
        while Cur.Kind <> tkEof do
        begin
          if Sym('(') or Sym('[') then
            Inc(Depth)
          else if Sym(')') or Sym(']') then
            Dec(Depth)
          else if (Depth <= 0) and (FPos > Before) and (Kw(kwProcedure) or Kw(kwFunction) or Kw(kwType) or
            Kw(kwImplementation) or Kw(kwConstructor) or Kw(kwDestructor) or Kw(kwInitialization)) and
            (Peek(-1).Text <> '=') and (Peek(-1).Text <> ':') then
            Break
          else if (Depth <= 0) and Sym(';') then
          begin
            Next;
            Break;
          end;
          Next;
        end;
      end;
    end;
    if FPos = Before then
      Next;
  end;
end;

function TParser.ParseDeclaration(AParent: TNode; AContext: TRoutineContext): Boolean;
var
  Section: TNode;
begin
  Result := True;
  case Cur.Keyword of
    kwType:
      begin
        Next;
        ParseTypeSection(AParent);
      end;
    kwConst:
      ParseConstSection(AParent, nkConstSection);
    kwResourcestring:
      ParseConstSection(AParent, nkResourceStrings);
    kwVar:
      ParseVarSection(AParent, nkVarSection);
    kwThreadvar:
      ParseVarSection(AParent, nkThreadVarSection);
    kwProcedure, kwFunction, kwConstructor, kwDestructor:
      ParseRoutine(AParent, AContext);
    kwClass:
      begin
        Next;
        ParseRoutine(AParent, AContext, True);
      end;
    kwUses:
      AParent.Add(ParseUses);
    kwLabel:
      begin
        Section := AParent.Add(Start(nkLabelSection));
        Next;
        while (Cur.Kind = tkIdentifier) or (Cur.Kind = tkNumber) do
        begin
          Section.Add(Finish(Start(nkLabel, Cur.Text)));
          Next;
          if not AcceptSym(',') then
            Break;
        end;
        ExpectSym(';');
        Finish(Section);
      end;
    kwExports:
      begin
        Section := AParent.Add(Start(nkExports));
        Next;
        repeat
          Section.Add(ParseExpression);
          // "index 1 name 'x' resident" and an overload's parameter list.
          while (Cur.Kind <> tkEof) and not Sym(',') and not Sym(';') do
            Next;
        until not AcceptSym(',');
        ExpectSym(';');
        Finish(Section);
      end;
  else
    if Sym('[') then
      ParseAttributes(AParent)
    else if Word('operator') then
      ParseRoutine(AParent, AContext)
    else if FFpc and Word('generic') and (Peek.Keyword in [kwProcedure, kwFunction, kwClass]) then
      Next
    else if Sym(';') then
      Next
    // FreePascal has properties outside of classes.
    else if FFpc and Kw(kwProperty) then
      ParseProperty(AParent, False)
    else
      Result := False;
  end;
end;

procedure TParser.ParseAttributes(AParent: TNode);
var
  Item: TNode;
begin
  while Sym('[') do
  begin
    Next;
    while (Cur.Kind <> tkEof) and not Sym(']') do
    begin
      Item := Start(nkAttribute);
      // "[Ref]", "[Weak]", "[assembly: X]" or a constructor call of the attribute class.
      if Cur.Kind = tkIdentifier then
      begin
        Item.Name := ReadMemberName;
        while AcceptSym('.') do
          Item.Name := Item.Name + '.' + ReadMemberName;
        if AcceptSym(':') and (Cur.Kind = tkIdentifier) then
          Item.Name := Item.Name + ':' + ReadMemberName;
        if AcceptSym('(') then
        begin
          while (Cur.Kind <> tkEof) and not Sym(')') do
          begin
            Item.Add(ParseArgument);
            if not AcceptSym(',') then
              Break;
          end;
          ExpectSym(')');
        end;
      end
      else
        Item.Add(ParseExpression);
      AParent.Add(Finish(Item));
      if not AcceptSym(',') then
        Break;
    end;
    ExpectSym(']');
  end;
end;

// "deprecated", "platform", "experimental", "library" and "align" after a declaration.
procedure TParser.ParseHints(ANode: TNode);
var
  Item: TNode;
begin
  while True do
    if Word('deprecated') then
    begin
      Item := ANode.Add(Start(nkDirective, 'deprecated'));
      Next;
      if Cur.Kind = tkString then
      begin
        Item.Add(Start(nkString, Cur.Text));
        Next;
      end;
    end
    else if Word('platform') or Word('experimental') or Word('unimplemented') or Kw(kwLibrary) then
    begin
      ANode.Add(Start(nkDirective, LowerCase(Cur.Text)));
      Next;
    end
    else if Word('align') and (Peek.Kind = tkNumber) then
    begin
      Next;
      Next;
    end
    // FreePascal: the register of a parameter or result.
    else if FFpc and Word('location') and (Peek.Kind = tkString) then
    begin
      Next;
      Next;
    end
    else
      Exit;
end;

// "^M^J", also with literals in between: "'a'^M'b'".
procedure TParser.JoinControlCharacters;
var
  After: Integer;
begin
  while Sym('^') and (Peek.Kind = tkIdentifier) and (Length(Peek.Text) = 1) and (Peek.Col = Cur.Col + 1) do
  begin
    Next;
    After := Cur.Col + 1;
    Next;
    if (Cur.Kind = tkString) and (Cur.Col = After) then
      Next;
  end;
end;

// FreePascal: "operator = (A, B: T) : Boolean" behind a section is a declaration of its own.
function TParser.IsOperatorHeading: Boolean;
begin
  Result := FFpc and Word('operator') and (Peek.Text = '=') and (Peek(2).Text = '(') and
    ((Peek(3).Keyword in [kwConst, kwVar, kwOut]) or (Peek(4).Text = ':') or (Peek(4).Text = ','));
end;

procedure TParser.ParseTypeSection(AParent: TNode);
var
  Section: TNode;
begin
  Section := AParent.Add(Start(nkTypeSection));
  while True do
  begin
    if Sym('[') then
      ParseAttributes(Section)
    else if IsOperatorHeading then
      Break
    else if (IsName and (Peek.Text <> ':') and (Peek.Text <> ',') and (Peek.Text <> '(') and (Peek.Text <> ';')) and
      ((Peek.Text = '=') or (Peek.Text = '<') or (FFpc and Word('generic') and IsName(1))) then
      ParseTypeDecl(Section)
    else
      Break;
  end;
  Finish(Section);
end;

procedure TParser.ParseTypeDecl(AParent: TNode);
var
  Decl, TypeNode: TNode;
begin
  if FFpc and Word('generic') and IsName(1) then
    Next;
  Decl := Start(nkTypeDecl);
  try
    Decl.Name := ReadIdentifier;
    if Sym('<') then
      ParseGenericParams(Decl);
    // ">=" closes generic parameters directly before "=".
    ExpectSym('=');
    if Accept(kwType) then
      Decl.Add(Finish(Start(nkDirective, 'type')));
    TypeNode := ParseType;
    Decl.Add(TypeNode);
    ParseHints(Decl);
    if not AcceptSym(';') then
      // The last declaration before "end" of a local type section.
      if not Kw(kwEnd) then
        Fail('";" expected');
    // "procedure(...); stdcall;"
    if (TypeNode.Kind = nkProcType) or (FFpc and (TypeNode.Kind = nkPointerType)) then
      while (Cur.Kind = tkIdentifier) and (MatchText(Cur.Text, CallingConventions) or
        (FFpc and MatchText(Cur.Text, ['far', 'near', 'cblock', 'mwpascal']))) and (Peek.Text <> '=') do
      begin
        TypeNode.Add(Finish(Start(nkDirective, LowerCase(Cur.Text))));
        Next;
        AcceptSym(';');
      end;
    ParseHints(Decl);
    AcceptSym(';');
  finally
    // A declaration with an error keeps what was read of it.
    AParent.Add(Finish(Decl));
  end;
end;

procedure TParser.ParseConstSection(AParent: TNode; AKind: TNodeKind);
var
  Section, Decl: TNode;
begin
  Section := AParent.Add(Start(nkConstSection));
  Section.Kind := AKind;
  Next;
  while True do
  begin
    if Sym('[') then
      ParseAttributes(Section)
    // FreePascal: "operator = (A, B: T) : Boolean" behind the constants is a declaration of its own.
    else if IsOperatorHeading then
      Break
    else if IsName and ((Peek.Text = '=') or (Peek.Text = ':')) then
    begin
      Decl := Section.Add(Start(nkConstDecl));
      Decl.Name := ReadIdentifier;
      if AcceptSym(':') then
        Decl.Add(ParseType);
      ParseHints(Decl);
      ExpectSym('=');
      Decl.Add(ParseConstValue);
      ParseHints(Decl);
      // FreePascal allows "external name" and "public name" here as well.
      while FFpc and (Word('external') or Word('public')) do
        ParseDirectives(Decl);
      Finish(Decl);
      if not AcceptSym(';') then
        Break;
    end
    else
      Break;
  end;
  Finish(Section);
end;

procedure TParser.ParseVarSection(AParent: TNode; AKind: TNodeKind);
var
  Section: TNode;
begin
  Section := AParent.Add(Start(AKind));
  Next;
  ParseVariables(Section, nkVarDecl);
  Finish(Section);
end;

// "A, B: T = value;" repeated. Used for variables and class variables.
procedure TParser.ParseVariables(AParent: TNode; AKind: TNodeKind);
var
  Names: TList<TNode>;
  Decl, TypeNode: TNode;
  I: Integer;
begin
  Names := TList<TNode>.Create;
  try
    while True do
    begin
      if Sym('[') then
      begin
        ParseAttributes(AParent);
        Continue;
      end;
      if not (IsName and ((Peek.Text = ',') or (Peek.Text = ':'))) then
        Break;
      Names.Clear;
      repeat
        Decl := AParent.Add(Start(AKind));
        Decl.Name := ReadIdentifier;
        Names.Add(Decl);
      until not AcceptSym(',');
      ExpectSym(':');
      TypeNode := ParseType;
      // The type node belongs to the first name; the others refer to its text.
      Names[0].Add(TypeNode);
      for I := 1 to Names.Count - 1 do
        Names[I].Add(TNode.Create(nkTypeAlias, NodeText(TypeNode)));
      Decl := Names[0];
      ParseHints(Decl);
      // FreePascal: "x: cint cvar; external;".
      if FFpc and (Word('cvar') or Word('external') or Word('export')) then
        ParseDirectives(Decl);
      if AcceptWord('absolute') then
        Decl.Add(ParseExpression)
      else if AcceptSym('=') then
        Decl.Add(ParseConstValue);
      ParseHints(Decl);
      for I := 0 to Names.Count - 1 do
        Finish(Names[I]);
      if not AcceptSym(';') then
        Break;
      // "external", "cvar", "export" and calling conventions of procedural variables.
      while (Cur.Kind = tkIdentifier) and (MatchText(Cur.Text, CallingConventions) or
        (FFpc and MatchText(Cur.Text, ['external', 'cvar', 'export', 'public']))) and (Peek.Text <> ':') and
        (Peek.Text <> ',') do
      begin
        ParseDirectives(Decl);
        AcceptSym(';');
      end;
      if AcceptSym('=') then
      begin
        Decl.Add(ParseConstValue);
        AcceptSym(';');
      end;
    end;
  finally
    Names.Free;
  end;
end;

function TParser.IsDirectiveStart: Boolean;
var
  Following: string;
begin
  if Kw(kwLibrary) then
    Exit(True);
  if Kw(kwInline) then
    Exit(True);
  if Cur.Kind <> tkIdentifier then
    Exit(False);
  Following := Peek.Text;
  // FreePascal: "compilerproc:fpc_in_copy_x".
  if FFpc and Word('compilerproc') and (Following = ':') then
    Exit(True);
  // "alias : 'name'" gives a routine a further name.
  if FFpc and Word('alias') and (Following = ':') and (Peek(2).Kind = tkString) then
    Exit(True);
  // A field of that name follows.
  if (Following = ':') or (Following = ',') then
    Exit(False);
  Result := MatchText(Cur.Text, Directives) or MatchText(Cur.Text, ['noreturn', 'delayed']) or
    (FFpc and (MatchText(Cur.Text, FpcDirectives) or
    (MatchText(Cur.Text, ['public', 'alias']) and (Peek.Is_('name') or (Following = ':')))));
end;

// Reads directives with their arguments and the ";" between them. True if the routine has no body.
function TParser.ParseDirectives(ARoutine: TNode): Boolean;
var
  Item: TNode;
  Name: string;
begin
  Result := False;
  while True do
  begin
    if FFpc and Sym('[') and ((Peek.Is_('public')) or Peek.Is_('alias') or Peek.Is_('external') or
      Peek.Is_('internproc') or Peek.Is_('internconst')) then
    begin
      while (Cur.Kind <> tkEof) and not Sym(']') do
        Next;
      ExpectSym(']');
      AcceptSym(';');
      Continue;
    end;
    if not IsDirectiveStart and not (FFpc and MatchText(Cur.Text, ['external', 'cvar', 'export', 'public'])) then
      Exit;
    Name := LowerCase(Cur.Text);
    Item := ARoutine.Add(Start(nkDirective, Name));
    Next;
    if (Name = 'forward') then
      Result := True
    else if (Name = 'external') or (Name = 'weakexternal') then
    begin
      Result := True;
      if not Sym(';') and (Cur.Kind <> tkEof) then
      begin
        if not (Word('name') or Word('index') or Word('delayed')) then
          Item.Add(ParseExpression);
        while Word('name') or Word('index') or Word('delayed') or Word('dependency') do
        begin
          var Which := LowerCase(Cur.Text);
          Next;
          if Which <> 'delayed' then
          begin
            Item.Add(ParseExpression);
            while AcceptSym(',') do
              Item.Add(ParseExpression);
          end;
        end;
      end;
    end
    else if (Name = 'message') or (Name = 'dispid') then
      Item.Add(ParseExpression)
    else if (Name = 'deprecated') and (Cur.Kind = tkString) then
      Next
    else if (Name = 'public') or (Name = 'alias') or (Name = 'section') then
    begin
      if AcceptWord('name') or AcceptSym(':') or (Name = 'section') then
        Item.Add(ParseExpression);
    end
    else if (Name = 'interrupt') and (Cur.Kind = tkNumber) then
      Next
    else if (Name = 'compilerproc') and AcceptSym(':') then
      Next
    else if Name = 'syscall' then
    begin
      // The library base and offset of AmigaOS and MorphOS; such a routine has no body.
      Result := True;
      while (Cur.Kind <> tkEof) and not Sym(';') do
        Next;
    end;
    Finish(Item);
    if not AcceptSym(';') then
      // Directives may follow each other without ";".
      if not IsDirectiveStart then
        Exit;
  end;
end;

procedure TParser.ParseParameters(AParent: TNode; const AClose: string);
var
  List, Param, TypeNode, Default: TNode;
  Names: TList<TNode>;
  Modifier: string;
  I: Integer;
begin
  List := AParent.Add(Start(nkParams));
  Names := TList<TNode>.Create;
  try
    while (Cur.Kind <> tkEof) and not Sym(AClose) do
    begin
      // "..." stands for the variable arguments of an external routine.
      if Sym('..') then
      begin
        Next;
        AcceptSym('.');
        Break;
      end;
      ParseAttributes(List);
      Modifier := '';
      if Kw(kwConst) or Kw(kwVar) or Kw(kwOut) or
        (Word('constref') and IsName(1)) then
        // "out" and "constref" can also be parameter names.
        if (Peek.Text <> ':') and (Peek.Text <> ',') then
        begin
          Modifier := LowerCase(Cur.Text);
          Next;
        end;
      ParseAttributes(List);
      Names.Clear;
      repeat
        Param := List.Add(Start(nkParam));
        Param.Name := ReadDeclaredName;
        if Modifier <> '' then
          Param.Add(Finish(Start(nkDirective, Modifier)));
        Names.Add(Param);
        if not AcceptSym(',') then
          Break;
        ParseAttributes(List);
      until False;
      TypeNode := nil;
      Default := nil;
      if AcceptSym(':') then
      begin
        TypeNode := ParseType;
        ParseHints(List);
        if AcceptSym('=') then
          Default := ParseExpression;
      end;
      for I := 0 to Names.Count - 1 do
      begin
        if TypeNode <> nil then
          if I = 0 then
            Names[I].Add(TypeNode)
          else
            Names[I].Add(TNode.Create(nkTypeAlias, NodeText(TypeNode)));
        Finish(Names[I]);
      end;
      if Default <> nil then
        Names.Last.Add(Default);
      if not AcceptSym(';') then
        Break;
    end;
  finally
    Names.Free;
  end;
  ExpectSym(AClose);
  Finish(List);
end;

procedure TParser.ParseRoutine(AParent: TNode; AContext: TRoutineContext; AClass: Boolean);
var
  Routine, ResultNode, Resolution: TNode;
  Name, KindWord: string;
  NoBody, IsOperator: Boolean;
begin
  Routine := Start(nkRoutine);
  if AClass then
  begin
    Routine.StartLine := Peek(-1).Line;
    Routine.StartCol := Peek(-1).Col;
    Routine.Add(TNode.Create(nkDirective, 'class'));
  end;
  KindWord := LowerCase(Cur.Text);
  Next;
  IsOperator := KindWord = 'operator';
  Routine.Add(TNode.Create(nkDirective, KindWord));
  try
    Routine.Line := Cur.Line;
    Routine.Col := Cur.Col;
    Name := '';
    if IsOperator and FFpc and not (IsName and ((Peek.Text = '.') or (Peek.Text = '('))) then
    begin
      // "operator + (a, b: T) r: T;" or "operator := (...)".
      Name := Cur.Text;
      Next;
    end
    else
    begin
      if (Cur.Kind = tkIdentifier) and (IsName or (AContext = rcClass)) then
      begin
        Name := Cur.Text;
        Next;
      end
      else
        Fail('routine name expected');
      var Part := Peek(-1);      // the last name of the heading
      while True do
      begin
        if Sym('<') then
        begin
          var Holder := TNode.Create(nkGenericParams);
          var Before := FPos;
          try
            try
              ParseGenericParams(Holder);
              // Parameters of the last part of the name describe the routine.
              if not Sym('.') and (Holder.Count > 0) then
                Routine.Add(Holder.Extract(0));
            except
              on EParseError do
              begin
                // "IEnumerator<string>.GetCurrent = GetCurrentStr" has type arguments.
                FPos := Before;
                ParseGenericArguments(Holder);
              end;
            end;
          finally
            Holder.Free;
          end;
        end;
        if not Sym('.') then
          Break;
        // The qualifying types keep their positions, so that references to them can be found.
        var Qualifier := TNode.Create(nkIdentifier, Part.Text);
        Qualifier.Line := Part.Line;
        Qualifier.Col := Part.Col;
        Qualifier.FileIndex := Part.FileIndex;
        Routine.Add(Qualifier);
        Next;
        Part := Cur;
        if AtRoutineHeading then
          Fail('method name expected');
        Routine.Line := Cur.Line;
        Routine.Col := Cur.Col;
        // Operators of a record may be named like symbols in FreePascal.
        if Cur.Kind = tkIdentifier then
          Name := Name + '.' + ReadMemberName
        else
        begin
          Name := Name + '.' + Cur.Text;
          Next;
        end;
      end;
    end;
    Routine.Name := Name;

    // "procedure IIntf.Method = Implementation;"
    if (AContext = rcClass) and Name.Contains('.') and Sym('=') then
    begin
      Next;
      Resolution := Start(nkResolution, Name);
      Resolution.Line := Routine.Line;
      Resolution.StartLine := Routine.StartLine;
      Resolution.Add(TNode.Create(nkIdentifier, ReadIdentifier));
      ExpectSym(';');
      AParent.Add(Finish(Resolution));
      FreeAndNil(Routine);
      Exit;
    end;

    if Sym('(') then
    begin
      Next;
      ParseParameters(Routine, ')');
    end;
    if IsOperator and IsName then
      // The name of the result variable of a FreePascal operator.
      Next;
    if AcceptSym(':') then
    begin
      ResultNode := Routine.Add(Start(nkResult));
      ParseAttributes(ResultNode);
      ResultNode.Add(ParseType);
      Finish(ResultNode);
    end;
    ParseHints(Routine);
    if not AcceptSym(';') then
      if not IsDirectiveStart and not Kw(kwEnd) and not Kw(kwBegin) then
        Fail('";" expected');
    NoBody := ParseDirectives(Routine);
    AcceptSym(';');
    if (AContext = rcImplementation) and not NoBody then
      ParseBody(Routine);
  finally
    if Routine <> nil then
      AParent.Add(Finish(Routine));
  end;
end;

// Local declarations and the block of a routine.
procedure TParser.ParseBody(ARoutine: TNode);
begin
  var Outer := FRoutine;
  FRoutine := Format('%s (line %d)', [ARoutine.Name, ARoutine.Line]);
  Inc(FDepth);
  try
    if FDepth > MaxDepth then
      Fail('routines are nested too deeply');
    ParseDeclarations(ARoutine, rcImplementation);
    if Kw(kwBegin) then
      ARoutine.Add(ParseBlock)
    else if Kw(kwAsm) then
      ARoutine.Add(ParseAsm)
    else if AtRoutineHeading then
    begin
      Report('"begin" expected, ' + FRoutine + ' has no block');
      Exit;
    end
    else
      Fail('"begin" expected');
    if not AcceptSym(';') and (Cur.Kind <> tkEof) and not Sym('.') then
      Report('";" expected after the routine');
  finally
    Dec(FDepth);
    FRoutine := Outer;
  end;
end;

{ Types }

procedure TParser.ExpectGenericClose;
var
  Token: TToken;
begin
  if Sym('>=') then
  begin
    // "TList<T>=" : split into ">" and "=".
    Token := Cur;
    Token.Text := '=';
    Token.Col := Token.Col + 1;
    FTokens.List[FPos] := Token;
    Exit;
  end;
  ExpectSym('>');
end;

procedure TParser.ParseGenericParams(AParent: TNode);
var
  List, Param, Constraint: TNode;
begin
  List := AParent.Add(Start(nkGenericParams));
  ExpectSym('<');
  repeat
    ParseAttributes(List);
    AcceptWord('const');
    Accept(kwConst);
    repeat
      Param := List.Add(Start(nkGenericParam));
      Param.Name := ReadIdentifier;
      Finish(Param);
    until not AcceptSym(',');
    if AcceptSym(':') then
      repeat
        Constraint := Param.Add(Start(nkConstraint));
        if Kw(kwClass) or Kw(kwRecord) or Kw(kwConstructor) or Kw(kwInterface) or Kw(kwObject) then
        begin
          Constraint.Name := LowerCase(Cur.Text);
          Next;
        end
        else
          Constraint.Add(ParseNamedType);
        Finish(Constraint);
      until not AcceptSym(',');
  until not AcceptSym(';');
  ExpectGenericClose;
  Finish(List);
end;

procedure TParser.ParseGenericArguments(AParent: TNode);
begin
  ExpectSym('<');
  repeat
    // "TDictionary<,>" names an open generic.
    if not Sym(',') and not Sym('>') then
      AParent.Add(ParseType);
  until not AcceptSym(',');
  ExpectGenericClose;
end;

function TParser.ParseNamedType: TNode;
var
  Part: TNode;
begin
  Result := Start(nkTypeName);
  try
    if FFpc and Word('specialize') and IsName(1) then
      Next;
    if Kw(kwString) or Kw(kwFile) then
    begin
      Result.Name := Cur.Text;
      Next;
    end
    else
      Result.Name := ReadIdentifier;
    while True do
    begin
      if Sym('<') then
      begin
        if Result.Count > 0 then
          // "A<T>.B<U>": the arguments of the outer part stay in the name.
          Result.Name := NodeText(Result);
        ParseGenericArguments(Result);
      end;
      if not (Sym('.') and (Peek.Kind = tkIdentifier)) then
        Break;
      Next;
      if Result.Count > 0 then
      begin
        Part := TNode.Create(nkTypeName, NodeText(Result));
        try
          while Result.Count > 0 do
            Result.Extract(0).Free;
          Result.Name := Part.Name;
        finally
          Part.Free;
        end;
      end;
      Result.Name := Result.Name + '.' + ReadMemberName;
    end;
    Finish(Result);
  except
    Result.Free;
    raise;
  end;
end;

function TParser.ParseProcType: TNode;
var
  IsFunction: Boolean;
  ResultNode: TNode;
begin
  Result := Start(nkProcType, LowerCase(Cur.Text));
  try
    IsFunction := Kw(kwFunction);
    if not (Kw(kwProcedure) or Kw(kwFunction)) then
      Fail('"procedure" or "function" expected');
    Next;
    if AcceptSym('(') then
      ParseParameters(Result, ')');
    if IsFunction and AcceptSym(':') then
    begin
      ResultNode := Result.Add(Start(nkResult));
      ParseAttributes(ResultNode);
      ResultNode.Add(ParseType);
      Finish(ResultNode);
    end;
    if Kw(kwOf) and (Peek.Keyword = kwObject) then
    begin
      Next;
      Next;
      Result.Add(TNode.Create(nkDirective, 'of object'));
    end
    else if FFpc and Kw(kwIs) and Peek.Is_('nested') then
    begin
      Next;
      Next;
    end;
    // Conventions without ";" in front: "procedure(...) of object stdcall".
    while True do
      if (Cur.Kind = tkIdentifier) and MatchText(Cur.Text, CallingConventions) then
      begin
        Result.Add(TNode.Create(nkDirective, LowerCase(Cur.Text)));
        Next;
      end
      else if Sym(';') and (Peek.Kind = tkIdentifier) and MatchText(Peek.Text, CallingConventions) and
        (Peek(2).Text <> ':') and (Peek(2).Text <> '=') then
        Next
      else
        Break;
    Finish(Result);
  except
    Result.Free;
    raise;
  end;
end;

function TParser.ParseType: TNode;
var
  Item, Low: TNode;
  Before: Integer;
begin
  Inc(FDepth);
  try
    if FDepth > MaxDepth then
      Fail('types are nested too deeply');
    if Accept(kwPacked) then
    else if FFpc and Word('bitpacked') and (Peek.Keyword <> kwNone) then
      Next;
    case Cur.Keyword of
      kwArray:
        begin
          Result := Start(nkArrayType);
          try
            Next;
            Item := nil;
            var Dimensions := TList<TNode>.Create;
            try
              if AcceptSym('[') then
              begin
                repeat
                  Low := ParseType;
                  Dimensions.Add(Low);
                until not AcceptSym(',');
                ExpectSym(']');
              end;
              Expect(kwOf, 'of');
              if Kw(kwConst) then
              begin
                Next;
                Result.Kind := nkOpenArrayOfConst;
              end
              else
                Item := ParseType;
              // The element type comes first, the index types follow.
              Result.Add(Item);
              for Low in Dimensions do
                Result.Add(Low);
              Dimensions.Clear;
            finally
              for Low in Dimensions do
                Low.Free;
              Dimensions.Free;
            end;
            Finish(Result);
          except
            Result.Free;
            raise;
          end;
        end;
      kwRecord:
        Result := ParseStructured(nkRecordType);
      kwClass:
        if Peek.Keyword = kwOf then
        begin
          Result := Start(nkClassOfType);
          Next;
          Next;
          Result.Add(ParseNamedType);
          Finish(Result);
        end
        else
          Result := ParseStructured(nkClassType);
      kwInterface:
        Result := ParseStructured(nkInterfaceType);
      kwDispinterface:
        Result := ParseStructured(nkDispinterfaceType);
      kwObject:
        Result := ParseStructured(nkObjectType);
      kwSet:
        begin
          Result := Start(nkSetType);
          try
            Next;
            Expect(kwOf, 'of');
            Result.Add(ParseType);
            Finish(Result);
          except
            Result.Free;
            raise;
          end;
        end;
      kwFile:
        begin
          Result := Start(nkFileType);
          Next;
          if Accept(kwOf) then
            Result.Add(ParseType);
          Finish(Result);
        end;
      kwString:
        begin
          Result := Start(nkStringType, Cur.Text);
          Next;
          if AcceptSym('[') then
          begin
            Result.Add(ParseExpression);
            ExpectSym(']');
          end;
          Finish(Result);
        end;
      kwProcedure, kwFunction:
        Result := ParseProcType;
    else
      if Sym('^') then
      begin
        Result := Start(nkPointerType);
        try
          Next;
          Result.Add(ParseType);
          Finish(Result);
        except
          Result.Free;
          raise;
        end;
      end
      else if Word('reference') and (Peek.Keyword = kwTo) then
      begin
        Next;
        Next;
        Result := ParseProcType;
        Result.Add(TNode.Create(nkDirective, 'reference'));
        // A block of the Objective-C runtime.
        if FFpc and Word('cblock') then
        begin
          Result.Add(TNode.Create(nkDirective, 'cblock'));
          Next;
        end;
      end
      else if FFpc and (Cur.Kind = tkIdentifier) and MatchText(Cur.Text, ['objcclass', 'objccategory', 'cppclass']) and
        (Peek.Text <> ';') then
        Result := ParseStructured(nkClassType)
      else if FFpc and Word('objcprotocol') then
        Result := ParseStructured(nkInterfaceType)
      // FreePascal: "type helper for X".
      else if FFpc and Word('helper') and (Peek.Keyword = kwFor) then
      begin
        Result := Start(nkHelperType, 'type');
        try
          Next;
          Next;
          Result.Add(ParseType);
          ParseMembers(Result);
          Expect(kwEnd, 'end');
          Finish(Result);
        except
          Result.Free;
          raise;
        end;
      end
      else if Sym('(') then
      begin
        Result := Start(nkEnumType);
        try
          // The values are then known only with the name of the type in front.
          if FSource.ScopedEnumsAt(FPos) then
            Result.Add(TNode.Create(nkDirective, 'scoped'));
          Next;
          repeat
            ParseAttributes(Result);
            Item := Result.Add(Start(nkEnumElement));
            Item.Name := ReadIdentifier;
            if AcceptSym('=') or AcceptSym(':=') then
              Item.Add(ParseExpression);
            ParseHints(Item);
            Finish(Item);
          until not AcceptSym(',');
          ExpectSym(')');
          Finish(Result);
          // "(a, b)..(c)" does not occur; an enumeration ends here.
        except
          Result.Free;
          raise;
        end;
      end
      else
      begin
        // A type name, or a range that begins with a constant expression.
        Before := FPos;
        if IsName then
        begin
          Result := ParseNamedType;
          if Sym('..') or Sym('(') or Sym('+') or Sym('-') or Sym('*') then
          begin
            Result.Free;
            FPos := Before;
          end
          else
            Exit;
        end;
        Low := ParseExpression;
        if Sym('..') then
        begin
          Result := StartAt(nkSubrangeType, Low);
          try
            var Range := StartAt(nkRange, Result.Extract(0));
            Result.Add(Range);
            Next;
            // Without comparisons: a "=" behind the range starts the value of a typed constant.
            Range.Add(ParseSimple);
            Finish(Range);
            Finish(Result);
          except
            Result.Free;
            raise;
          end;
        end
        else if (Low.Kind = nkCall) and (Low[0].Kind = nkIdentifier) then
        begin
          // "AnsiString(1252)" names a code page.
          Result := TNode.Create(nkTypeName, Low[0].Name);
          Result.Line := Low.Line;
          Result.Col := Low.Col;
          Result.StartLine := Low.StartLine;
          Result.StartCol := Low.StartCol;
          Result.EndLine := Low.EndLine;
          Result.EndCol := Low.EndCol;
          Low.Free;
        end
        else
        begin
          // Index bounds such as "0..Max - 1" were read; a single constant is an index type by name.
          Result := Low;
          if Result.Kind <> nkIdentifier then
          begin
            Result.Free;
            Fail('type expected');
          end;
          Result.Kind := nkTypeName;
        end;
      end;
    end;
  finally
    Dec(FDepth);
  end;
end;

function TParser.ParseStructured(AKind: TNodeKind): TNode;
var
  Ancestors, Guid: TNode;
begin
  Result := Start(AKind, LowerCase(Cur.Text));
  try
    Next;
    SkipExternal;
    if (AKind = nkClassType) or (AKind = nkRecordType) then
    begin
      while Word('abstract') or Word('sealed') do
      begin
        Result.Add(TNode.Create(nkDirective, LowerCase(Cur.Text)));
        Next;
      end;
      if Word('helper') and ((Peek.Keyword = kwFor) or (Peek.Text = '(')) then
      begin
        Next;
        Result.Kind := nkHelperType;
      end;
    end;
    if AKind = nkClassType then
      Result.Name := 'class'
    else if AKind = nkRecordType then
      Result.Name := 'record';
    if Sym('(') then
    begin
      Ancestors := Result.Add(Start(nkAncestors));
      Next;
      while not Sym(')') and (Cur.Kind <> tkEof) do
      begin
        Ancestors.Add(ParseNamedType);
        if not AcceptSym(',') then
          Break;
      end;
      ExpectSym(')');
      Finish(Ancestors);
    end;
    if Result.Kind = nkHelperType then
    begin
      Expect(kwFor, 'for');
      Result.Add(ParseType);
    end;
    // A forward declaration or a class without members.
    if Sym(';') and ((AKind = nkClassType) or (AKind = nkInterfaceType) or (AKind = nkDispinterfaceType)) and
      (Result.Kind <> nkHelperType) then
      Exit(Finish(Result));
    if (AKind in [nkInterfaceType, nkDispinterfaceType]) and Sym('[') and
      ((Peek.Kind = tkString) or (Peek(2).Text = ']')) then
    begin
      Next;
      Guid := Result.Add(Start(nkGuid, Cur.Text));
      Next;
      ExpectSym(']');
      Finish(Guid);
    end;
    ParseMembers(Result);
    Expect(kwEnd, 'end');
    // "end align 16", "end align(16)" or "end align SizeOf(Pointer)".
    if Word('align') and (Peek.Text <> ':') and (Peek.Text <> ',') then
    begin
      Next;
      ParseExpression.Free;
    end;
    SkipExternal;
    Finish(Result);
  except
    on E: EParseError do
    begin
      Report(E.Message);
      // Keep the members read so far and pass the rest of the type.
      var Level := 1;
      while (Cur.Kind <> tkEof) and (Level > 0) and not Kw(kwImplementation) do
      begin
        if Kw(kwRecord) then
          Inc(Level)
        else if Kw(kwEnd) then
          Dec(Level);
        Next;
      end;
      Finish(Result);
    end;
  end;
end;

// "external name 'NSView'" of a class that a FreePascal program takes from another language.
procedure TParser.SkipExternal;
begin
  if not (FFpc and Word('external') and (Peek.Text <> ':')) then
    Exit;
  Next;
  if AcceptWord('name') then
    ParseExpression.Free;
end;

procedure TParser.ParseMembers(AType: TNode);
var
  Item: TNode;
  Before: Integer;
begin
  while (Cur.Kind <> tkEof) and not Kw(kwEnd) do
  begin
    Before := FPos;
    try
      case Cur.Keyword of
        kwProcedure, kwFunction, kwConstructor, kwDestructor:
          ParseRoutine(AType, rcClass);
        kwClass:
          begin
            Next;
            if Kw(kwVar) then
            begin
              Next;
              Item := AType.Add(TNode.Create(nkVisibility, 'class var'));
              ParseVariables(AType, nkField);
            end
            else if Kw(kwThreadvar) then
            begin
              Next;
              ParseVariables(AType, nkField);
            end
            else if Kw(kwProperty) then
              ParseProperty(AType, True)
            else if Kw(kwConst) or Kw(kwType) then
              // The word "class" adds nothing here.
            else
              ParseRoutine(AType, rcClass, True);
          end;
        kwProperty:
          ParseProperty(AType, False);
        kwVar:
          begin
            Next;
            ParseVariables(AType, nkField);
          end;
        kwThreadvar:
          begin
            Next;
            ParseVariables(AType, nkField);
          end;
        kwConst:
          ParseConstSection(AType, nkConstSection);
        kwType:
          begin
            Next;
            ParseTypeSection(AType);
          end;
        kwCase:
          ParseVariantPart(AType);
        kwImplementation, kwInitialization, kwBegin:
          Fail('"end" expected');
      else
        if Sym('[') then
          ParseAttributes(AType)
        else if Sym(';') then
          Next
        else if Word('strict') and (Peek.Kind = tkIdentifier) and MatchText(Peek.Text, ['private', 'protected']) then
        begin
          Next;
          AType.Add(Finish(Start(nkVisibility, 'strict ' + LowerCase(Cur.Text))));
          Next;
        end
        else if (Cur.Kind = tkIdentifier) and (MatchText(Cur.Text,
          ['private', 'protected', 'public', 'published', 'automated']) or
          (FFpc and MatchText(Cur.Text, ['required', 'optional']))) and (Peek.Text <> ':') and (Peek.Text <> ',') then
        begin
          AType.Add(Finish(Start(nkVisibility, LowerCase(Cur.Text))));
          Next;
        end
        else if Word('operator') then
          ParseRoutine(AType, rcClass)
        else if FFpc and Word('generic') and (Peek.Keyword in [kwProcedure, kwFunction, kwClass]) then
          Next
        else if IsName or (FFpc and (Cur.Kind = tkIdentifier) and (Peek.Text = ':') and not Kw(kwEnd)) then
          ParseField(AType)
        else
          Fail('member expected');
      end;
    except
      on E: EParseError do
      begin
        Report(E.Message);
        var Depth := 0;
        while Cur.Kind <> tkEof do
        begin
          if Sym('(') or Sym('[') then
            Inc(Depth)
          else if Sym(')') or Sym(']') then
            Dec(Depth)
          else if Kw(kwEnd) or Kw(kwImplementation) then
            Break
          else if Sym(';') and (Depth <= 0) then
          begin
            Next;
            Break;
          end;
          Next;
        end;
        if Kw(kwImplementation) then
          raise;
      end;
    end;
    if FPos = Before then
      Next;
  end;
end;

procedure TParser.ParseField(AType: TNode);
var
  Names: TList<TNode>;
  Field, TypeNode: TNode;
  I: Integer;
begin
  Names := TList<TNode>.Create;
  try
    repeat
      Field := AType.Add(Start(nkField));
      Field.Name := ReadDeclaredName;
      Names.Add(Field);
    until not AcceptSym(',');
    ExpectSym(':');
    TypeNode := ParseType;
    Names[0].Add(TypeNode);
    for I := 1 to Names.Count - 1 do
      Names[I].Add(TNode.Create(nkTypeAlias, NodeText(TypeNode)));
    ParseHints(Names[0]);
    for I := 0 to Names.Count - 1 do
      Finish(Names[I]);
    // The last field needs no ";" before "end" or ")".
    AcceptSym(';');
  finally
    Names.Free;
  end;
end;

procedure TParser.ParseProperty(AType: TNode; AClassProperty: Boolean);
var
  Prop, Specifier: TNode;
  Name: string;
begin
  Prop := Start(nkProperty);
  Next;
  if AClassProperty then
    Prop.Add(TNode.Create(nkDirective, 'class'));
  try
    Prop.Line := Cur.Line;
    Prop.Col := Cur.Col;
    Prop.Name := ReadIdentifier;
    if AcceptSym('[') then
      ParseParameters(Prop, ']');
    if AcceptSym(':') then
      Prop.Add(ParseType);
    while (Cur.Kind = tkIdentifier) and MatchText(Cur.Text,
      ['index', 'read', 'write', 'stored', 'default', 'nodefault', 'implements', 'dispid', 'readonly', 'writeonly',
      'add', 'remove']) do
    begin
      Specifier := Prop.Add(Start(nkSpecifier, LowerCase(Cur.Text)));
      Next;
      if not MatchText(Specifier.Name, ['nodefault', 'readonly', 'writeonly']) then
      begin
        Specifier.Add(ParseExpression);
        while (Specifier.Name = 'implements') and AcceptSym(',') do
          Specifier.Add(ParseExpression);
      end;
      Finish(Specifier);
    end;
    ParseHints(Prop);
    AcceptSym(';');
    // "default;" marks the default array property; "stored" and others may follow it.
    while (Cur.Kind = tkIdentifier) and MatchText(Cur.Text,
      ['default', 'deprecated', 'platform', 'experimental', 'unimplemented', 'stored']) and
      (Peek.Text <> ':') and (Peek.Text <> ',') do
    begin
      Name := LowerCase(Cur.Text);
      Next;
      Specifier := Prop.Add(TNode.Create(nkSpecifier, Name + ' array'));
      if (Name = 'deprecated') and (Cur.Kind = tkString) then
        Next
      else if Name = 'stored' then
        Specifier.Add(ParseExpression);
      AcceptSym(';');
    end;
  finally
    AType.Add(Finish(Prop));
  end;
end;

procedure TParser.ParseVariantPart(AType: TNode);
var
  Part, Branch: TNode;
begin
  Part := AType.Add(Start(nkVariantPart));
  Next;
  // "case Tag: Type of" or "case Type of".
  if IsName and (Peek.Text = ':') then
  begin
    var Tag := Part.Add(Start(nkField));
    Tag.Name := ReadIdentifier;
    Next;
    Tag.Add(ParseType);
    Finish(Tag);
  end
  else
    ParseType.Free;
  Expect(kwOf, 'of');
  while (Cur.Kind <> tkEof) and not Kw(kwEnd) and not Sym(')') do
  begin
    Branch := Part.Add(Start(nkVariantBranch));
    repeat
      Branch.Add(ParseExpression);
      if AcceptSym('..') then
        Branch.Add(ParseExpression);
    until not AcceptSym(',');
    ExpectSym(':');
    ExpectSym('(');
    while (Cur.Kind <> tkEof) and not Sym(')') do
    begin
      if Kw(kwCase) then
        ParseVariantPart(Branch)
      else if Sym('[') then
        ParseAttributes(Branch)
      else
        ParseField(Branch);
    end;
    ExpectSym(')');
    Finish(Branch);
    if not AcceptSym(';') then
      Break;
  end;
  Finish(Part);
end;

{ Statements }

function TParser.ParseBlock: TNode;
begin
  Result := Start(nkBlock);
  Next;
  ParseStatements(Result);
  if not Accept(kwEnd) then
    Report(Unclosed('end'));
  Finish(Result);
end;

// Statements up to "end", "until", "except", "finally" or "else", which the caller expects.
procedure TParser.ParseStatements(AParent: TNode);
var
  Before, Depth: Integer;
begin
  while Cur.Kind <> tkEof do
  begin
    case Cur.Keyword of
      kwEnd, kwUntil, kwExcept, kwFinally, kwElse, kwFinalization, kwImplementation:
        Exit;
    end;
    if AtRoutineHeading then
      Exit;
    Before := FPos;
    try
      AParent.Add(ParseStatement);
      if not AcceptSym(';') then
        case Cur.Keyword of
          kwEnd, kwUntil, kwExcept, kwFinally, kwElse, kwFinalization:
        else
          if (Cur.Kind <> tkEof) and not AtRoutineHeading then
            Fail('";" expected');
        end;
    except
      on E: EParseError do
      begin
        Report(E.Message);
        Depth := 0;
        while Cur.Kind <> tkEof do
        begin
          if Kw(kwBegin) or Kw(kwCase) or Kw(kwTry) then
            Inc(Depth)
          else if Kw(kwEnd) then
          begin
            if Depth = 0 then
              Break;
            Dec(Depth);
          end
          else if Sym(';') and (Depth = 0) then
          begin
            Next;
            Break;
          end
          else if Kw(kwImplementation) or Kw(kwInitialization) or AtRoutineHeading then
            Exit;
          Next;
        end;
      end;
    end;
    if FPos = Before then
      Next;
  end;
end;

function TParser.ParseInlineVar(AKind: TNodeKind): TNode;
var
  Name: TNode;
begin
  Result := Start(AKind);
  try
    Next;
    ParseAttributes(Result);
    repeat
      Name := Result.Add(Start(nkVarDecl));
      Name.Name := ReadIdentifier;
      Finish(Name);
    until not AcceptSym(',');
    if AcceptSym(':') then
      Result.Add(ParseType);
    if (AKind = nkInlineVar) and AcceptSym(':=') then
      Result.Add(ParseExpression)
    else if (AKind = nkInlineConst) and AcceptSym('=') then
      Result.Add(ParseConstValue);
    Finish(Result);
  except
    Result.Free;
    raise;
  end;
end;

// The statements of an assembler block are not analyzed.
function TParser.ParseAsm: TNode;
begin
  Result := Start(nkAsmBlock);
  Next;
  while Cur.Kind <> tkEof do
  begin
    if Kw(kwEnd) and (Peek(-1).Text <> '@') and (Peek(-1).Text <> '.') or AtRoutineHeading then
      Break;
    Next;
  end;
  if not Accept(kwEnd) then
    Report(Unclosed('end'));
  // FreePascal: the list of modified registers.
  if FFpc and Sym('[') then
  begin
    while (Cur.Kind <> tkEof) and not Sym(']') do
      Next;
    Next;
  end;
  Finish(Result);
end;

function TParser.ParseCase: TNode;
var
  Branch, Other, Item: TNode;
begin
  Result := Start(nkCase);
  try
    Next;
    Result.Add(ParseExpression);
    Expect(kwOf, 'of');
    while (Cur.Kind <> tkEof) and not Kw(kwEnd) and not Kw(kwElse) and not Word('otherwise') do
    begin
      Branch := Result.Add(Start(nkCaseBranch));
      repeat
        Item := ParseExpression;
        if Sym('..') then
        begin
          Item := StartAt(nkRange, Item);
          Next;
          Item.Add(ParseExpression);
          Finish(Item);
        end;
        Branch.Add(Item);
      until not AcceptSym(',');
      ExpectSym(':');
      if not Sym(';') and not Kw(kwEnd) and not Kw(kwElse) then
        Branch.Add(ParseStatement);
      Finish(Branch);
      if not AcceptSym(';') then
        Break;
    end;
    if Kw(kwElse) or Word('otherwise') then
    begin
      Other := Result.Add(Start(nkElse));
      Next;
      ParseStatements(Other);
      Finish(Other);
    end;
    Expect(kwEnd, 'end');
    Finish(Result);
  except
    Result.Free;
    raise;
  end;
end;

function TParser.ParseFor: TNode;
var
  Variable: TNode;
begin
  Result := Start(nkFor);
  try
    Next;
    if Kw(kwVar) then
    begin
      Variable := Result.Add(Start(nkInlineVar));
      Next;
      var Name := Variable.Add(Start(nkVarDecl));
      Name.Name := ReadIdentifier;
      Finish(Name);
      if AcceptSym(':') then
        Variable.Add(ParseType);
      Finish(Variable);
    end
    else
      Result.Add(ParsePostfix(ParsePrimary));
    if Accept(kwIn) then
    begin
      Result.Kind := nkForIn;
      Result.Add(ParseExpression);
    end
    else
    begin
      ExpectSym(':=');
      Result.Add(ParseExpression);
      if Kw(kwDownto) then
        Result.Name := 'downto'
      else if not Kw(kwTo) then
        Fail('"to" expected');
      Next;
      Result.Add(ParseExpression);
      // FreePascal and Delphi have no "step".
    end;
    Expect(kwDo, 'do');
    Result.Add(ParseSubStatement);
    Finish(Result);
  except
    Result.Free;
    raise;
  end;
end;

function TParser.ParseTry: TNode;
var
  Block, Part, Handler: TNode;
begin
  Result := Start(nkTry);
  try
    Next;
    Block := Result.Add(Start(nkBlock));
    ParseStatements(Block);
    Finish(Block);
    if Kw(kwFinally) then
    begin
      Part := Result.Add(Start(nkFinally));
      Next;
      ParseStatements(Part);
      Finish(Part);
    end
    else if Kw(kwExcept) then
    begin
      Part := Result.Add(Start(nkExcept));
      Next;
      if Word('on') and IsName(1) then
      begin
        while Word('on') do
        begin
          Handler := Part.Add(Start(nkHandler));
          Next;
          // "on E: EClass do" or "on EClass do".
          if IsName and (Peek.Text = ':') then
          begin
            Handler.Line := Cur.Line;
            Handler.Col := Cur.Col;
            Handler.Name := ReadIdentifier;
            Next;
          end;
          Handler.Add(ParseNamedType);
          Expect(kwDo, 'do');
          if not Sym(';') and not Kw(kwEnd) and not Kw(kwElse) then
            Handler.Add(ParseStatement);
          Finish(Handler);
          if not AcceptSym(';') then
            Break;
        end;
        if Kw(kwElse) then
        begin
          var Other := Part.Add(Start(nkElse));
          Next;
          ParseStatements(Other);
          Finish(Other);
        end;
      end
      else
        ParseStatements(Part);
      Finish(Part);
    end
    else if AtRoutineHeading then
      Fail(Unclosed('except" or "finally'))
    else
      Fail('"except" or "finally" expected');
    Expect(kwEnd, 'end');
    Finish(Result);
  except
    Result.Free;
    raise;
  end;
end;

// The statement of "then", "else" and "do": an empty one is an empty block, so its place is kept.
function TParser.ParseSubStatement: TNode;
begin
  Result := ParseStatement;
  if Result = nil then
    Result := Start(nkBlock);
end;

// Nil for the empty statement.
function TParser.ParseStatement: TNode;
var
  Target: TNode;
  Operator_: string;
begin
  Result := nil;
  // The empty statement, as in "if A then else B".
  if (Cur.Keyword in [kwEnd, kwElse, kwUntil, kwExcept, kwFinally]) or AtRoutineHeading then
    Exit;
  Inc(FDepth);
  try
    if FDepth > MaxDepth then
      Fail('statements are nested too deeply');
    case Cur.Keyword of
      kwBegin:
        Result := ParseBlock;
      kwIf:
        begin
          Result := Start(nkIf);
          try
            Next;
            Result.Add(ParseExpression);
            Expect(kwThen, 'then');
            Result.Add(ParseSubStatement);
            if Accept(kwElse) then
            begin
              var Other := Result.Add(Start(nkElse));
              Other.Add(ParseSubStatement);
              Finish(Other);
            end;
            Finish(Result);
          except
            Result.Free;
            raise;
          end;
        end;
      kwCase:
        Result := ParseCase;
      kwFor:
        Result := ParseFor;
      kwWhile:
        begin
          Result := Start(nkWhile);
          try
            Next;
            Result.Add(ParseExpression);
            Expect(kwDo, 'do');
            Result.Add(ParseSubStatement);
            Finish(Result);
          except
            Result.Free;
            raise;
          end;
        end;
      kwRepeat:
        begin
          Result := Start(nkRepeat);
          try
            Next;
            var Body := Result.Add(Start(nkBlock));
            ParseStatements(Body);
            Finish(Body);
            Expect(kwUntil, 'until');
            Result.Add(ParseExpression);
            Finish(Result);
          except
            Result.Free;
            raise;
          end;
        end;
      kwWith:
        begin
          Result := Start(nkWith);
          try
            Next;
            repeat
              Result.Add(ParseExpression);
            until not AcceptSym(',');
            Expect(kwDo, 'do');
            Result.Add(ParseSubStatement);
            Finish(Result);
          except
            Result.Free;
            raise;
          end;
        end;
      kwTry:
        Result := ParseTry;
      kwRaise:
        begin
          Result := Start(nkRaise);
          try
            Next;
            if not (Sym(';') or Kw(kwEnd) or Kw(kwElse) or Kw(kwUntil) or Kw(kwFinally) or Kw(kwExcept)) then
            begin
              Result.Add(ParseExpression);
              if AcceptWord('at') then
              begin
                Result.Add(ParseExpression);
                // FreePascal: "raise E at Address, Frame".
                while AcceptSym(',') do
                  Result.Add(ParseExpression);
              end;
            end;
            Finish(Result);
          except
            Result.Free;
            raise;
          end;
        end;
      kwGoto:
        begin
          Result := Start(nkGoto);
          Next;
          Result.Name := Cur.Text;
          Next;
          Finish(Result);
        end;
      kwVar:
        Result := ParseInlineVar(nkInlineVar);
      kwConst:
        Result := ParseInlineVar(nkInlineConst);
      kwAsm:
        Result := ParseAsm;
    else
      if Sym(';') then
        Exit;
      // A label: "name:" or "10:".
      if ((Cur.Kind = tkNumber) or IsName) and (Peek.Text = ':') then
      begin
        Result := Start(nkLabel, Cur.Text);
        Next;
        Next;
        if not Sym(';') and not Kw(kwEnd) then
          Result.Add(ParseStatement);
        Exit(Finish(Result));
      end;
      Target := ParseExpression;
      if Sym(':=') or Sym('+=') or Sym('-=') or Sym('*=') or Sym('/=') then
      begin
        Operator_ := Cur.Text;
        Result := StartAt(nkAssign, Target, Operator_);
        try
          Next;
          Result.Add(ParseExpression);
          Finish(Result);
        except
          Result.Free;
          raise;
        end;
      end
      else
      begin
        if (Target.Kind = nkBinary) and (Target.Name = '=') then
          FSource.Report(Target.FileIndex, Target.Line, Target.Col, '":=" expected, "=" only compares');
        Result := TNode.Create(nkExpressionStatement);
        Result.Line := Target.Line;
        Result.Col := Target.Col;
        Result.StartLine := Target.StartLine;
        Result.StartCol := Target.StartCol;
        Result.EndLine := Target.EndLine;
        Result.EndCol := Target.EndCol;
        Result.FileIndex := Target.FileIndex;
        Result.Add(Target);
      end;
    end;
  finally
    Dec(FDepth);
  end;
end;

{ Expressions }

function TParser.Binary(ALeft: TNode; const AOperator: string; ARight: TNode): TNode;
begin
  Result := TNode.Create(nkBinary, AOperator);
  Result.Line := ALeft.Line;
  Result.Col := ALeft.Col;
  Result.StartLine := ALeft.StartLine;
  Result.StartCol := ALeft.StartCol;
  Result.EndLine := ARight.EndLine;
  Result.EndCol := ARight.EndCol;
  Result.FileIndex := ALeft.FileIndex;
  Result.Add(ALeft);
  Result.Add(ARight);
end;

// Relational operators bind weakest.
function TParser.ParseExpression: TNode;
var
  Op: string;
begin
  Inc(FDepth);
  try
    if FDepth > MaxDepth then
      Fail('expression is nested too deeply');
    Result := ParseSimple;
    try
      while True do
      begin
        Op := '';
        case Cur.Keyword of
          kwIn:
            Op := 'in';
          kwIs:
            if Peek.Keyword = kwNot then
            begin
              Next;
              Op := 'is not';
            end
            else
              Op := 'is';
          kwNot:
            if Peek.Keyword = kwIn then
            begin
              Next;
              Op := 'not in';
            end;
        else
          if (Cur.Kind = tkSymbol) and MatchStr(Cur.Text, ['=', '<>', '<', '>', '<=', '>=']) then
            Op := Cur.Text;
          // FreePascal symmetric difference "><".
          if FFpc and (Op = '>') and (Peek.Text = '<') and (Peek.Col = Cur.Col + 1) then
          begin
            Next;
            Op := '><';
          end;
        end;
        if Op = '' then
          Break;
        Next;
        Result := Binary(Result, Op, ParseSimple);
      end;
    except
      Result.Free;
      raise;
    end;
  finally
    Dec(FDepth);
  end;
end;

function TParser.ParseSimple: TNode;
var
  Op: string;
begin
  Result := ParseTerm;
  try
    while True do
    begin
      if Sym('+') or Sym('-') or Kw(kwOr) or Kw(kwXor) then
        Op := LowerCase(Cur.Text)
      else
        Break;
      Next;
      Result := Binary(Result, Op, ParseTerm);
    end;
  except
    Result.Free;
    raise;
  end;
end;

function TParser.ParseTerm: TNode;
var
  Op: string;
begin
  Result := ParseFactor;
  try
    while True do
    begin
      if Sym('*') or Sym('/') or Kw(kwDiv) or Kw(kwMod) or Kw(kwAnd) or Kw(kwShl) or Kw(kwShr) or Kw(kwAs) or
        Sym('**') or Sym('<<') then
        Op := LowerCase(Cur.Text)
      else if Sym('>') and (Peek.Text = '>') and (Peek.Col = Cur.Col + 1) then
      begin
        Next;
        Op := 'shr';
      end
      else
        Break;
      Next;
      Result := Binary(Result, Op, ParseFactor);
    end;
  except
    Result.Free;
    raise;
  end;
end;

function TParser.ParseFactor: TNode;
var
  Op: string;
begin
  if Kw(kwNot) or Sym('-') or Sym('+') then
    Op := LowerCase(Cur.Text)
  else if Sym('@') then
    Op := '@'
  else
    Exit(ParsePostfix(ParsePrimary));
  Inc(FDepth);
  try
    if FDepth > MaxDepth then
      Fail('expression is nested too deeply');
    if Op = '@' then
    begin
      Result := Start(nkAddressOf);
      Next;
      AcceptSym('@');
    end
    else
    begin
      Result := Start(nkUnary, Op);
      Next;
    end;
    try
      Result.Add(ParseFactor);
      Finish(Result);
    except
      Result.Free;
      raise;
    end;
  finally
    Dec(FDepth);
  end;
end;

function TParser.ParsePrimary: TNode;
var
  Item: TNode;
begin
  case Cur.Kind of
    tkNumber:
      begin
        Result := Start(nkNumber, Cur.Text);
        Next;
        Exit;
      end;
    tkString:
      begin
        // Only assembler code, which is not read as expressions, writes double quotes.
        if Cur.Text.StartsWith('"') then
          Report('a string is written in single quotes');
        Result := Start(nkString, Cur.Text);
        Next;
        // "'a'^M" joins control characters to a literal.
        JoinControlCharacters;
        Exit;
      end;
  end;
  case Cur.Keyword of
    kwNil:
      begin
        Result := Start(nkNil, 'nil');
        Next;
      end;
    kwIf:
      // The conditional expression of Delphi 13.
      begin
        Result := Start(nkConditional);
        try
          Next;
          Result.Add(ParseExpression);
          Expect(kwThen, 'then');
          Result.Add(ParseExpression);
          Expect(kwElse, 'else');
          Result.Add(ParseExpression);
          Finish(Result);
        except
          Result.Free;
          raise;
        end;
      end;
    kwInherited:
      begin
        Result := Start(nkInherited, 'inherited');
        Next;
        try
          if Cur.Kind = tkIdentifier then
            if IsName then
            begin
              Item := Start(nkIdentifier);
              Item.Name := ReadIdentifier;
              Finish(Item);
              if Sym('<') then
              begin
                var Generic := TryGeneric(Item);
                if Generic <> nil then
                  Item := Generic;
              end;
              Result.Add(Item);
            end;
          Finish(Result);
        except
          Result.Free;
          raise;
        end;
      end;
    kwProcedure, kwFunction:
      Result := ParseAnonymousMethod;
    kwString, kwFile:
      begin
        Result := Start(nkIdentifier, Cur.Text);
        Next;
      end;
    kwArray:
      // "High(array of ...)" does not exist; this is a type argument of an intrinsic.
      begin
        Result := ParseType;
      end;
  else
    if Sym('(') then
    begin
      Result := Start(nkParen);
      try
        Next;
        Result.Add(ParseExpression);
        ExpectSym(')');
        Finish(Result);
      except
        Result.Free;
        raise;
      end;
    end
    else if Sym('[') then
    begin
      Result := Start(nkSet);
      try
        Next;
        while not Sym(']') and (Cur.Kind <> tkEof) do
        begin
          Item := ParseExpression;
          if Sym('..') then
          begin
            Item := StartAt(nkRange, Item);
            Next;
            Item.Add(ParseExpression);
            Finish(Item);
          end;
          Result.Add(Item);
          if not AcceptSym(',') then
            Break;
        end;
        ExpectSym(']');
        Finish(Result);
      except
        Result.Free;
        raise;
      end;
    end
    else if Sym('^') and (Peek.Kind = tkIdentifier) and (Length(Peek.Text) = 1) then
    begin
      // A control character such as ^M.
      Result := Start(nkString);
      Next;
      Result.Name := '^' + Cur.Text;
      Next;
      JoinControlCharacters;
      Finish(Result);
    end
    else if IsName then
    begin
      if FFpc and Word('specialize') and IsName(1) then
        Next;
      Result := Start(nkIdentifier, Cur.Text);
      Next;
    end
    else
    begin
      Result := nil;
      Fail('expression expected');
    end;
  end;
end;

// Argument lists take "value:width:digits" of Write and Str, and "Name := value" of OLE calls.
function TParser.ParseArgument: TNode;
begin
  Result := ParseExpression;
  try
    if Sym(':=') then
    begin
      Result := StartAt(nkNamedArg, Result);
      Next;
      Result.Add(ParseExpression);
      Finish(Result);
    end
    else
      while Sym(':') do
      begin
        Result := StartAt(nkFormatArg, Result);
        Next;
        Result.Add(ParseExpression);
        Finish(Result);
      end;
  except
    Result.Free;
    raise;
  end;
end;

// "<" after a name starts type arguments if a matching ">" is followed by what can follow a generic name.
function TParser.TryGeneric(ABase: TNode): TNode;
var
  Before, Diagnostics, Level: Integer;
  Probe: Integer;
  Token: TToken;
begin
  Result := nil;
  // A quick look for the closing bracket avoids parsing comparisons as types.
  Probe := 1;
  Level := 1;
  while Level > 0 do
  begin
    Token := Peek(Probe);
    if Token.Kind = tkSymbol then
    begin
      if Token.Text = '<' then
        Inc(Level)
      else if Token.Text = '>' then
        Dec(Level)
      else if (Token.Text <> '.') and (Token.Text <> ',') and (Token.Text <> '^') then
        Exit;
    end
    else if not ((Token.Kind = tkIdentifier) and
      ((Token.Keyword = kwNone) or (Token.Keyword in [kwString, kwArray, kwOf, kwSet, kwFile]))) then
      Exit;
    Inc(Probe);
    if Probe > 64 then
      Exit;
  end;
  Token := Peek(Probe);
  if not (((Token.Kind = tkSymbol) and MatchStr(Token.Text, ['.', '(', ')', ';', ',', ']', '=', '<>', '['])) or
    (Token.Keyword in [kwThen, kwDo, kwEnd, kwElse, kwAnd, kwOr, kwOf]) or (Token.Kind = tkEof)) then
    Exit;
  Before := FPos;
  Diagnostics := FSource.Diagnostics.Count;
  Result := StartAt(nkGeneric, ABase);
  try
    ParseGenericArguments(Result);
    Finish(Result);
  except
    on EParseError do
    begin
      Result.Extract(0);
      FreeAndNil(Result);
      FPos := Before;
      while FSource.Diagnostics.Count > Diagnostics do
        FSource.Diagnostics.Delete(FSource.Diagnostics.Count - 1);
    end;
  end;
end;

function TParser.ParsePostfix(ABase: TNode): TNode;
var
  Node: TNode;
begin
  Result := ABase;
  try
    while True do
    begin
      if Sym('.') then
      begin
        Next;
        // An unfinished "Value." must not swallow the "end" of a following line.
        if (Cur.Keyword <> kwNone) and (Cur.Keyword <> kwOut) and (Cur.Line > Peek(-1).Line) then
          Fail('identifier expected');
        Node := StartAt(nkMember, Result);
        Result := Node;
        Node.Line := Cur.Line;
        Node.Col := Cur.Col;
        Node.Name := ReadMemberName;
        Finish(Node);
      end
      else if Sym('(') then
      begin
        Node := StartAt(nkCall, Result);
        Result := Node;
        Node.Line := Node[0].Line;
        Node.Col := Node[0].Col;
        Next;
        while not Sym(')') and (Cur.Kind <> tkEof) do
        begin
          Node.Add(ParseArgument);
          if not AcceptSym(',') then
            Break;
        end;
        ExpectSym(')');
        Finish(Node);
      end
      else if Sym('[') then
      begin
        Node := StartAt(nkIndex, Result);
        Result := Node;
        Next;
        while not Sym(']') and (Cur.Kind <> tkEof) do
        begin
          Node.Add(ParseExpression);
          // "mem[segment:offset]" of the DOS targets counts as two indexes.
          // "Items[1..High(Items)]" passes a part of an array.
          if not AcceptSym(',') and not (FFpc and (AcceptSym(':') or AcceptSym('..'))) then
            Break;
        end;
        ExpectSym(']');
        Finish(Node);
      end
      else if Sym('^') then
      begin
        Node := StartAt(nkDeref, Result);
        Result := Node;
        Next;
        Finish(Node);
      end
      else if Sym('<') and (Result.Kind in [nkIdentifier, nkMember]) then
      begin
        Node := TryGeneric(Result);
        if Node = nil then
          Break;
        Result := Node;
      end
      else
        Break;
    end;
  except
    Result.Free;
    raise;
  end;
end;

function TParser.ParseAnonymousMethod: TNode;
var
  ResultNode: TNode;
begin
  if AtRoutineHeading then
    Fail('expression expected');
  Result := Start(nkAnonymousMethod, LowerCase(Cur.Text));
  try
    Next;
    if AcceptSym('(') then
      ParseParameters(Result, ')');
    if AcceptSym(':') then
    begin
      ResultNode := Result.Add(Start(nkResult));
      ResultNode.Add(ParseType);
      Finish(ResultNode);
    end;
    while (Cur.Kind = tkIdentifier) and MatchText(Cur.Text, CallingConventions) do
      Next;
    ParseDeclarations(Result, rcImplementation);
    if Kw(kwBegin) then
      Result.Add(ParseBlock)
    else if Kw(kwAsm) then
      Result.Add(ParseAsm)
    else
      Fail('"begin" expected');
    Finish(Result);
  except
    Result.Free;
    raise;
  end;
end;

// The value of a typed constant: an expression, an array "(a, b)" or a record "(X: 1; Y: 2)".
function TParser.ParseConstValue: TNode;
var
  Before: Integer;
  Field: TNode;
begin
  if not Sym('(') then
    Exit(ParseExpression);
  Inc(FDepth);
  try
    if FDepth > MaxDepth then
      Fail('constant is nested too deeply');
    Before := FPos;
    Result := Start(nkAggregate);
    try
      Next;
      if (Cur.Kind = tkIdentifier) and (Peek.Text = ':') then
      begin
        while (Cur.Kind = tkIdentifier) and (Peek.Text = ':') do
        begin
          Field := Result.Add(Start(nkFieldValue, Cur.Text));
          Next;
          Next;
          Field.Add(ParseConstValue);
          Finish(Field);
          if not AcceptSym(';') then
            Break;
        end;
        ExpectSym(')');
      end
      else
      begin
        while not Sym(')') and (Cur.Kind <> tkEof) do
        begin
          Result.Add(ParseConstValue);
          if not AcceptSym(',') then
            Break;
        end;
        ExpectSym(')');
        // "(1 + 2) * 3" was an expression after all.
        if not (Sym(';') or Sym(',') or Sym(')') or (Cur.Kind = tkEof) or Kw(kwEnd) or Word('deprecated') or
          Word('platform')) then
        begin
          FreeAndNil(Result);
          FPos := Before;
          Exit(ParseExpression);
        end;
      end;
      Finish(Result);
    except
      Result.Free;
      raise;
    end;
  finally
    Dec(FDepth);
  end;
end;

function ParseExpressionText(const AText: string): TParseResult;
var
  Parser: TParser;
  Profile: TProfile;
begin
  Result := TParseResult.Create;
  try
    Profile := TProfile.Create(dlDelphi, True);
    try
      Result.FSource := Preprocess(AText, 'expression', Profile);
    finally
      Profile.Free;
    end;
    Parser := TParser.Create(Result.FSource);
    try
      Result.FRoot := Parser.RunExpression;
    finally
      Parser.Free;
    end;
  except
    Result.Free;
    raise;
  end;
  if Result.FRoot = nil then
    FreeAndNil(Result);
end;

function ParseSource(const ASource, AFileName: string; AProfile: TProfile): TParseResult;
var
  Parser: TParser;
begin
  Result := TParseResult.Create;
  try
    Result.FSource := Preprocess(ASource, AFileName, AProfile);
    Parser := TParser.Create(Result.FSource);
    try
      Result.FRoot := Parser.Run;
    finally
      Parser.Free;
    end;
  except
    Result.Free;
    raise;
  end;
end;

end.
