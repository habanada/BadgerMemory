{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Evaluates conditional directives, expands include files and FreePascal macros, and delivers the tokens the
// compiler of the chosen dialect and platform would see.
unit BadgerMemory.Preprocessor;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections, BadgerMemory.Lexer;

type
  TDialect = (dlDelphi, dlFpc);

  TDiagnostic = record
    FileName: string;
    Line: Integer;
    Col: Integer;
    Message: string;
  end;

  // The configuration a file is read with.
  TProfile = class
  private
    FDialect: TDialect;
    FDefines: TDictionary<string, string>;
    FIncludePaths: TStringList;
    FCompilerVersion: Double;
    FPointerSize: Integer;
  public
    constructor Create(ADialect: TDialect; AWin64: Boolean = True);
    destructor Destroy; override;
    procedure Define(const AName: string; const AValue: string = '');
    property Dialect: TDialect read FDialect;
    // Names are lower case.
    property Defines: TDictionary<string, string> read FDefines;
    property IncludePaths: TStringList read FIncludePaths;
    property CompilerVersion: Double read FCompilerVersion;
    property PointerSize: Integer read FPointerSize;
  end;

  TComment = record
    Text: string;
    Line: Integer;
    EndLine: Integer;
    FileIndex: Integer;
  end;

  TPreprocessed = class
  public
    // Token indexes at which {$SCOPEDENUMS} switches, on at the first one.
    ScopedChanges: TList<Integer>;
    Files: TStringList;          // index 0 is the main file
    Tokens: TList<TToken>;       // ends with one tkEof
    Comments: TList<TComment>;
    Diagnostics: TList<TDiagnostic>;
    Dialect: TDialect;
    function ScopedEnumsAt(AToken: Integer): Boolean;
    constructor Create;
    destructor Destroy; override;
    procedure Report(AFileIndex, ALine, ACol: Integer; const AMessage: string);
  end;

// The caller owns the result. AProfile is not changed: defines of the source stay local to the run.
function Preprocess(const ASource, AFileName: string; AProfile: TProfile): TPreprocessed;
// FreePascal if the text carries a mode directive or the extension belongs to it.
function DetectDialect(const ASource, AFileName: string): TDialect;
function ReadSourceFile(const AFile: string): string;

implementation

uses
  System.IOUtils, System.Character, System.StrUtils, System.Math;

const
  MaxIncludeDepth = 20;
  MaxTokens = 8000000;

type
  TConditional = record
    Active: Boolean;     // the current branch is read
    Taken: Boolean;      // some branch of this block was read
    Outer: Boolean;      // the surrounding block is read
  end;

  TRun = class
  private
    FResult: TPreprocessed;
    FProfile: TProfile;
    FDefines: TDictionary<string, string>;
    FStack: TList<TConditional>;
    FMacros: Boolean;
    FNested: Boolean;
    FDepth: Integer;
    FExpanding: TList<string>;
    FSwitches: TDictionary<Char, Boolean>;   // as set by {$R+} and the like
    function Reading: Boolean;
    procedure ProcessSource(const ASource: string; AFileIndex: Integer);
    procedure Directive(const AToken: TToken; ALexer: TLexer);
    procedure Include(const AName: string; const AToken: TToken);
    function Evaluate(const AExpression: string; const AToken: TToken): Boolean;
    procedure Switches(const AText: string);
    function SwitchState(const AText: string): Boolean;
    procedure Emit(const AToken: TToken);
  public
    constructor Create(AResult: TPreprocessed; AProfile: TProfile);
    destructor Destroy; override;
  end;

  // Evaluates the expression of {$IF}. Unknown names count as zero.
  TExpression = class
  private
    FLexer: TLexer;
    FToken: TToken;
    FDefines: TDictionary<string, string>;
    FProfile: TProfile;
    FSeen: TList<TToken>;    // the source read so far
    // True if the file declares the name above; AValue is its number, if it is a numeric constant.
    function DeclaredBefore(const AName: string; out AValue: Double): Boolean;
    procedure Next;
    function Primary: Double;
    function Unary: Double;
    function Product: Double;
    function Sum: Double;
    function Comparison: Double;
  public
    constructor Create(const AText: string; ADefines: TDictionary<string, string>; AProfile: TProfile;
      ASeen: TList<TToken>);
    destructor Destroy; override;
    function Value: Double;
  end;

{ TProfile }

constructor TProfile.Create(ADialect: TDialect; AWin64: Boolean);
var
  Name: string;
begin
  inherited Create;
  FDialect := ADialect;
  FDefines := TDictionary<string, string>.Create;
  FIncludePaths := TStringList.Create;
  FPointerSize := IfThen(AWin64, 8, 4);
  Define('MSWINDOWS');
  Define('WINDOWS');
  if AWin64 then
  begin
    Define('WIN64');
    Define('CPUX64');
    Define('CPU64');
    Define('CPU64BITS');
    Define('CPUX86_64');
    Define('CPUAMD64');
  end
  else
  begin
    Define('WIN32');
    Define('CPUX86');
    Define('CPU386');
    Define('CPUI386');
    Define('CPU32');
    Define('CPU32BITS');
  end;
  if ADialect = dlDelphi then
  begin
    FCompilerVersion := 37.0;
    for Name in ['VER370', 'UNICODE', 'CONDITIONALEXPRESSIONS', 'DCC', 'ASSEMBLER', 'MANAGED_RECORD', 'NATIVECODE'] do
      Define(Name);
  end
  else
  begin
    FCompilerVersion := 0;
    for Name in ['FPC', 'VER3', 'VER3_2', 'VER3_2_2', 'FPC_LITTLE_ENDIAN', 'FPC_HAS_FEATURE_CLASSES'] do
      Define(Name);
    Define('FPC_FULLVERSION', '30202');
    Define('FPC_VERSION', '3');
    Define('FPC_RELEASE', '2');
    Define('FPC_PATCH', '2');
  end;
end;

destructor TProfile.Destroy;
begin
  FIncludePaths.Free;
  FDefines.Free;
  inherited;
end;

procedure TProfile.Define(const AName, AValue: string);
begin
  FDefines.AddOrSetValue(LowerCase(AName), AValue);
end;

{ TPreprocessed }

function TPreprocessed.ScopedEnumsAt(AToken: Integer): Boolean;
var
  Change: Integer;
begin
  Result := False;
  for Change in ScopedChanges do
    if Change <= AToken then
      Result := not Result;
end;

constructor TPreprocessed.Create;
begin
  inherited Create;
  Files := TStringList.Create;
  Tokens := TList<TToken>.Create;
  ScopedChanges := TList<Integer>.Create;
  Comments := TList<TComment>.Create;
  Diagnostics := TList<TDiagnostic>.Create;
end;

destructor TPreprocessed.Destroy;
begin
  Diagnostics.Free;
  Comments.Free;
  Tokens.Free;
  ScopedChanges.Free;
  Files.Free;
  inherited;
end;

procedure TPreprocessed.Report(AFileIndex, ALine, ACol: Integer; const AMessage: string);
var
  Item: TDiagnostic;
begin
  if Diagnostics.Count >= 100 then
    Exit;
  Item.FileName := '';
  if (AFileIndex >= 0) and (AFileIndex < Files.Count) then
    Item.FileName := Files[AFileIndex];
  Item.Line := ALine;
  Item.Col := ACol;
  Item.Message := AMessage;
  Diagnostics.Add(Item);
end;

{ TExpression }

constructor TExpression.Create(const AText: string; ADefines: TDictionary<string, string>; AProfile: TProfile;
  ASeen: TList<TToken>);
begin
  FSeen := ASeen;
  inherited Create;
  FLexer := TLexer.Create(AText);
  FDefines := ADefines;
  FProfile := AProfile;
  Next;
end;

destructor TExpression.Destroy;
begin
  FLexer.Free;
  inherited;
end;

procedure TExpression.Next;
begin
  repeat
    FToken := FLexer.Next;
  until FToken.Kind <> tkComment;
end;

function TExpression.DeclaredBefore(const AName: string; out AValue: Double): Boolean;
var
  I: Integer;
  Following: string;
begin
  Result := False;
  AValue := 0;
  for I := FSeen.Count - 1 downto 1 do
    if SameText(FSeen[I].Text, AName) and (I + 1 < FSeen.Count) then
    begin
      Following := FSeen[I + 1].Text;
      if (Following = '=') and (I + 2 < FSeen.Count) and (FSeen[I + 2].Kind = tkNumber) then
      begin
        TryStrToFloat(FSeen[I + 2].Text.Replace('_', ''), AValue, TFormatSettings.Invariant);
        Exit(True);
      end;
      if (Following = '=') or (Following = ':') or (FSeen[I - 1].Keyword in [kwProcedure, kwFunction]) then
        Exit(True);
    end;
end;

function TExpression.Primary: Double;
var
  Name, Argument: string;
  Depth: Integer;
  Constant: Double;
begin
  Result := 0;
  if FToken.IsSymbol('(') then
  begin
    Next;
    Result := Comparison;
    if FToken.IsSymbol(')') then
      Next;
  end
  else if FToken.Kind = tkNumber then
  begin
    Name := FToken.Text.Replace('_', '');
    if not TryStrToFloat(Name, Result, TFormatSettings.Invariant) then
      Result := StrToInt64Def(Name, 0);
    Next;
  end
  else if FToken.Kind = tkIdentifier then
  begin
    Name := LowerCase(FToken.Text);
    Next;
    if FToken.IsSymbol('(') then
    begin
      // Defined(X), Declared(X), SizeOf(T), High(T) and the like.
      Next;
      Argument := '';
      Depth := 0;
      while (FToken.Kind <> tkEof) and not (FToken.IsSymbol(')') and (Depth = 0)) do
      begin
        if FToken.IsSymbol('(') then
          Inc(Depth)
        else if FToken.IsSymbol(')') then
          Dec(Depth);
        Argument := Argument + LowerCase(FToken.Text);
        Next;
      end;
      Next;
      if Name = 'defined' then
        Result := Ord(FDefines.ContainsKey(Argument))
      else if Name = 'declared' then
        // Only the declarations of this file are known here.
        Result := Ord(DeclaredBefore(Argument, Constant))
      else if Name = 'sizeof' then
      begin
        if (Argument = 'byte') or (Argument = 'ansichar') then
          Result := 1
        else if (Argument = 'char') or (Argument = 'word') then
          Result := 2
        else if (Argument = 'integer') or (Argument = 'cardinal') or (Argument = 'longint') then
          Result := 4
        else if Argument = 'extended' then
          Result := IfThen(FProfile.PointerSize = 8, 8, 10)
        else
          Result := FProfile.PointerSize;
      end;
    end
    // MacPas: "defined NAME" without parentheses.
    else if (Name = 'defined') and (FToken.Kind = tkIdentifier) then
    begin
      Result := Ord(FDefines.ContainsKey(LowerCase(FToken.Text)));
      Next;
    end
    else if Name = 'compilerversion' then
      Result := FProfile.CompilerVersion
    else if Name = 'rtlversion' then
      Result := FProfile.CompilerVersion
    else if (Name = 'true') then
      Result := 1
    else if FDefines.ContainsKey(Name) then
    begin
      if not TryStrToFloat(FDefines[Name], Result, TFormatSettings.Invariant) then
        // MacPas sets switches with "{$setc NAME := FALSE}".
        Result := Ord(not SameText(FDefines[Name], 'false'));
    end
    // A numeric constant declared above.
    else if DeclaredBefore(Name, Constant) then
      Result := Constant;
  end
  else if FToken.Kind <> tkEof then
    Next;
end;

function TExpression.Unary: Double;
begin
  if FToken.Keyword = kwNot then
  begin
    Next;
    Result := Ord(Unary = 0);
  end
  else if FToken.IsSymbol('-') then
  begin
    Next;
    Result := -Unary;
  end
  else if FToken.IsSymbol('+') then
  begin
    Next;
    Result := Unary;
  end
  else
    Result := Primary;
end;

function TExpression.Product: Double;
var
  Right: Double;
begin
  Result := Unary;
  while True do
    if FToken.IsSymbol('*') then
    begin
      Next;
      Result := Result * Unary;
    end
    else if FToken.IsSymbol('/') or (FToken.Keyword = kwDiv) then
    begin
      Next;
      Right := Unary;
      if Right <> 0 then
        Result := Result / Right;
    end
    else if FToken.Keyword = kwAnd then
    begin
      Next;
      Right := Unary;
      Result := Ord((Result <> 0) and (Right <> 0));
    end
    else
      Exit;
end;

function TExpression.Sum: Double;
var
  Right: Double;
begin
  Result := Product;
  while True do
    if FToken.IsSymbol('+') then
    begin
      Next;
      Result := Result + Product;
    end
    else if FToken.IsSymbol('-') then
    begin
      Next;
      Result := Result - Product;
    end
    else if (FToken.Keyword = kwOr) or (FToken.Keyword = kwXor) then
    begin
      var IsXor := FToken.Keyword = kwXor;
      Next;
      Right := Product;
      if IsXor then
        Result := Ord((Result <> 0) xor (Right <> 0))
      else
        Result := Ord((Result <> 0) or (Right <> 0));
    end
    else
      Exit;
end;

function TExpression.Comparison: Double;
var
  Op: string;
  Right: Double;
begin
  Result := Sum;
  while (FToken.Kind = tkSymbol) and MatchStr(FToken.Text, ['=', '<>', '<', '>', '<=', '>=']) do
  begin
    Op := FToken.Text;
    Next;
    Right := Sum;
    if Op = '=' then
      Result := Ord(SameValue(Result, Right))
    else if Op = '<>' then
      Result := Ord(not SameValue(Result, Right))
    else if Op = '<' then
      Result := Ord(Result < Right)
    else if Op = '>' then
      Result := Ord(Result > Right)
    else if Op = '<=' then
      Result := Ord(Result <= Right)
    else
      Result := Ord(Result >= Right);
  end;
end;

function TExpression.Value: Double;
begin
  Result := Comparison;
end;

{ TRun }

constructor TRun.Create(AResult: TPreprocessed; AProfile: TProfile);
var
  Pair: TPair<string, string>;
begin
  FSwitches := TDictionary<Char, Boolean>.Create;
  inherited Create;
  FResult := AResult;
  FProfile := AProfile;
  FDefines := TDictionary<string, string>.Create;
  for Pair in AProfile.Defines do
    FDefines.Add(Pair.Key, Pair.Value);
  FStack := TList<TConditional>.Create;
  FExpanding := TList<string>.Create;
  // The default mode of FreePascal allows nested comments.
  FNested := AProfile.Dialect = dlFpc;
end;

destructor TRun.Destroy;
begin
  FSwitches.Free;
  FExpanding.Free;
  FStack.Free;
  FDefines.Free;
  inherited;
end;

function TRun.Reading: Boolean;
begin
  Result := (FStack.Count = 0) or (FStack.Last.Active and FStack.Last.Outer);
end;

procedure TRun.Emit(const AToken: TToken);
var
  Value: string;
  Lexer: TLexer;
  Token: TToken;
begin
  if FResult.Tokens.Count >= MaxTokens then
    Exit;
  if FMacros and (AToken.Kind = tkIdentifier) and FDefines.TryGetValue(LowerCase(AToken.Text), Value) and
    (Value <> '') and not FExpanding.Contains(LowerCase(AToken.Text)) and (FExpanding.Count < 16) then
  begin
    FExpanding.Add(LowerCase(AToken.Text));
    Lexer := TLexer.Create(Value, AToken.FileIndex);
    try
      repeat
        Token := Lexer.Next;
        if (Token.Kind = tkEof) or (Token.Kind = tkComment) then
          Continue;
        // The expansion reports the position of the macro name.
        Token.Line := AToken.Line;
        Token.Col := AToken.Col;
        Token.EndLine := AToken.EndLine;
        Token.EndCol := AToken.EndCol;
        Token.Offset := AToken.Offset;
        Emit(Token);
      until Token.Kind = tkEof;
    finally
      Lexer.Free;
      FExpanding.Delete(FExpanding.Count - 1);
    end;
    Exit;
  end;
  FResult.Tokens.Add(AToken);
end;

procedure TRun.ProcessSource(const ASource: string; AFileIndex: Integer);
var
  Lexer: TLexer;
  Token: TToken;
  Comment: TComment;
begin
  Lexer := TLexer.Create(ASource, AFileIndex);
  try
    repeat
      Lexer.NestedComments := FNested;
      Token := Lexer.Next;
      case Token.Kind of
        tkEof:
          Break;
        tkDirective:
          Directive(Token, Lexer);
        tkComment:
          if Reading then
          begin
            Comment.Text := Token.Text;
            Comment.Line := Token.Line;
            Comment.EndLine := Token.EndLine;
            Comment.FileIndex := AFileIndex;
            FResult.Comments.Add(Comment);
          end;
        tkUnknown:
          if Reading then
            FResult.Report(AFileIndex, Token.Line, Token.Col, 'unterminated comment');
      else
        if Reading then
        begin
          // A literal ends on its line; an odd number of quotes means that the closing one is missing.
          if (Token.Kind = tkString) and ((Token.Text[1] = '''') or (Token.Text[1] = '#')) and
            Odd(Token.Text.CountChar('''')) and
            not Token.Text.Contains(#10) then
            FResult.Report(AFileIndex, Token.Line, Token.Col, 'unterminated string');
          Emit(Token);
        end;
      end;
    until False;
  finally
    Lexer.Free;
  end;
end;

// "R+" or "R+,Q-"; anything else in the directive is no switch.
procedure TRun.Switches(const AText: string);
var
  Part: string;
begin
  for Part in AText.Split([',']) do
  begin
    var Item := Part.Trim;
    if (Length(Item) = 2) and Item[1].IsLetter and CharInSet(Item[2], ['+', '-']) then
      FSwitches.AddOrSetValue(UpCase(Item[1]), Item[2] = '+');
  end;
end;

// The argument of {$IFOPT}; switches never set count as off.
function TRun.SwitchState(const AText: string): Boolean;
var
  Item: string;
  State: Boolean;
begin
  Item := AText.Trim;
  Result := False;
  if Length(Item) < 2 then
    Exit;
  if not FSwitches.TryGetValue(UpCase(Item[1]), State) then
    State := False;
  Result := State = (Item[2] = '+');
end;

function TRun.Evaluate(const AExpression: string; const AToken: TToken): Boolean;
var
  Expression: TExpression;
begin
  Expression := TExpression.Create(AExpression, FDefines, FProfile, FResult.Tokens);
  try
    Result := Expression.Value <> 0;
  finally
    Expression.Free;
  end;
end;

procedure TRun.Include(const AName: string; const AToken: TToken);
var
  Name, Candidate, Folder, Found: string;
  I, Index: Integer;
begin
  Name := AName.Trim([' ', '''', '"']);
  if Name = '' then
    Exit;
  if Name.StartsWith('*') then
    Name := ChangeFileExt(ExtractFileName(FResult.Files[AToken.FileIndex]), Name.Substring(1));
  if ExtractFileExt(Name) = '' then
    Name := Name + '.inc';
  Name := Name.Replace('/', PathDelim);
  Found := '';
  Folder := ExtractFilePath(FResult.Files[AToken.FileIndex]);
  Candidate := Folder + Name;
  if TFile.Exists(Candidate) then
    Found := Candidate
  else
    for I := 0 to FProfile.IncludePaths.Count - 1 do
    begin
      Candidate := IncludeTrailingPathDelimiter(FProfile.IncludePaths[I]) + Name;
      if TFile.Exists(Candidate) then
      begin
        Found := Candidate;
        Break;
      end;
    end;
  if Found = '' then
  begin
    FResult.Report(AToken.FileIndex, AToken.Line, AToken.Col, 'include file not found: ' + Name);
    Exit;
  end;
  if FDepth >= MaxIncludeDepth then
    Exit;
  Index := FResult.Files.Add(Found);
  Inc(FDepth);
  try
    ProcessSource(ReadSourceFile(Found), Index);
  finally
    Dec(FDepth);
  end;
end;

procedure TRun.Directive(const AToken: TToken; ALexer: TLexer);
var
  Text, Name, Rest, Key, Value: string;
  I, Position: Integer;
  Block: TConditional;
  Condition: Boolean;
begin
  // Without the braces or "(*" and "*)".
  Text := AToken.Text;
  if Text.StartsWith('{') then
    Text := Text.Substring(2, Length(Text) - 3)
  else
    Text := Text.Substring(3, Length(Text) - 5);
  I := 1;
  while (I <= Length(Text)) and (Text[I].IsLetter or (Text[I] = '_')) do
    Inc(I);
  Name := UpperCase(Copy(Text, 1, I - 1));
  Rest := Copy(Text, I, MaxInt).Trim;
  // The directive names of MacPas.
  if FResult.Dialect = dlFpc then
    case IndexStr(Name, ['IFC', 'ELIFC', 'ELSEC', 'ENDC', 'DEFINEC', 'UNDEFC', 'SETC']) of
      0:
        Name := 'IF';
      1:
        Name := 'ELSEIF';
      2:
        Name := 'ELSE';
      3:
        Name := 'ENDIF';
      4, 6:
        Name := 'DEFINE';
      5:
        Name := 'UNDEF';
    end;

  if (Name = 'SCOPEDENUMS') and Reading and
    ((SameText(Rest, 'ON') or (Rest = '+')) <> Odd(FResult.ScopedChanges.Count)) then
    FResult.ScopedChanges.Add(FResult.Tokens.Count);

  if (Length(Name) = 1) and Reading then
    Switches(Name + Rest);

  if MatchStr(Name, ['IFDEF', 'IFNDEF', 'IF', 'IFOPT']) then
  begin
    Block.Outer := Reading;
    Condition := False;
    if Block.Outer then
    begin
      Key := LowerCase(Rest.Split([' ', #9, #13, #10])[0]);
      if Name = 'IFDEF' then
        Condition := FDefines.ContainsKey(Key)
      else if Name = 'IFNDEF' then
        Condition := not FDefines.ContainsKey(Key)
      else if Name = 'IF' then
        Condition := Evaluate(Rest, AToken)
      else
        Condition := SwitchState(Rest);
    end;
    Block.Active := Condition;
    Block.Taken := Condition;
    FStack.Add(Block);
  end
  else if (Name = 'ELSE') or (Name = 'ELSEIF') then
  begin
    if FStack.Count = 0 then
    begin
      FResult.Report(AToken.FileIndex, AToken.Line, AToken.Col, '{$' + Name + '} without {$IF}');
      Exit;
    end;
    Block := FStack.Last;
    Condition := False;
    if Block.Outer and not Block.Taken then
      if Name = 'ELSE' then
        Condition := True
      else
        Condition := Evaluate(Rest, AToken);
    Block.Active := Condition;
    Block.Taken := Block.Taken or Condition;
    FStack[FStack.Count - 1] := Block;
  end
  else if (Name = 'ENDIF') or (Name = 'IFEND') then
  begin
    if FStack.Count = 0 then
      FResult.Report(AToken.FileIndex, AToken.Line, AToken.Col, '{$' + Name + '} without {$IF}')
    else
      FStack.Delete(FStack.Count - 1);
  end
  else if not Reading then
    Exit
  else if Name = 'DEFINE' then
  begin
    Value := '';
    Position := Pos(':=', Rest);
    if Position > 0 then
    begin
      Value := Copy(Rest, Position + 2, MaxInt).Trim.TrimRight([';']);
      Rest := Copy(Rest, 1, Position - 1).Trim;
    end;
    if Rest <> '' then
      FDefines.AddOrSetValue(LowerCase(Rest.Split([' ', #9])[0]), Value);
  end
  else if Name = 'UNDEF' then
  begin
    if Rest <> '' then
      FDefines.Remove(LowerCase(Rest.Split([' ', #9])[0]));
  end
  else if Name = 'MACRO' then
    FMacros := SameText(Rest, 'ON') or (Rest = '+')
  else if Name = 'MODE' then
  begin
    FResult.Dialect := dlFpc;
    Key := LowerCase(Rest);
    FNested := (Key = 'objfpc') or (Key = 'fpc');
  end
  else if Name = 'MODESWITCH' then
  begin
    if ContainsText(Rest, 'nestedcomments') then
      FNested := not Rest.EndsWith('-');
  end
  else if Name = 'NESTEDCOMMENTS' then
    FNested := SameText(Rest, 'ON') or (Rest = '+')
  else if (Name = 'INCLUDE') or ((Name = 'I') and (Rest <> '') and not CharInSet(Rest[1], ['+', '-'])) then
  begin
    // {$I %DATE%} inserts a text of the compiler.
    if not Rest.StartsWith('%') then
      Include(Rest, AToken)
    else
    begin
      var Inserted := AToken;
      Inserted.Kind := tkString;
      Inserted.Keyword := kwNone;
      Inserted.Text := '''' + Rest + '''';
      Emit(Inserted);
    end;
  end;
end;

{ Functions }

function DetectDialect(const ASource, AFileName: string): TDialect;
var
  Extension: string;
  Lexer: TLexer;
  Token: TToken;
  Depth, Count: Integer;
  Upper: string;
begin
  Extension := LowerCase(ExtractFileExt(AFileName));
  if (Extension = '.pp') or (Extension = '.lpr') or (Extension = '.lpk') then
    Exit(dlFpc);
  Result := dlDelphi;
  if Pos('{$mode', LowerCase(ASource)) = 0 then
    Exit;
  // A mode directive inside a conditional block belongs to code that both compilers read.
  Lexer := TLexer.Create(ASource);
  try
    Depth := 0;
    Count := 0;
    repeat
      Token := Lexer.Next;
      if Token.Kind = tkDirective then
      begin
        Upper := UpperCase(Token.Text);
        if Upper.StartsWith('{$IF') then
          Inc(Depth)
        else if Upper.StartsWith('{$ENDIF') or Upper.StartsWith('{$IFEND') then
          Dec(Depth)
        else if Upper.StartsWith('{$MODE ') and (Depth <= 0) then
          Exit(dlFpc);
      end;
      Inc(Count);
    until (Token.Kind = tkEof) or (Token.Keyword = kwImplementation) or (Count > 2000);
  finally
    Lexer.Free;
  end;
end;

function ReadSourceFile(const AFile: string): string;
var
  Bytes: TBytes;
  Encoding: TEncoding;
  Skip: Integer;
begin
  Bytes := TFile.ReadAllBytes(AFile);
  Encoding := nil;
  Skip := TEncoding.GetBufferEncoding(Bytes, Encoding, TEncoding.ANSI);
  if Skip = 0 then
    try
      Result := TEncoding.UTF8.GetString(Bytes);
      if (Result <> '') or (Length(Bytes) = 0) then
        Exit;
    except
      on EEncodingError do
        ;
    end;
  Result := Encoding.GetString(Bytes, Skip, Length(Bytes) - Skip);
end;

function Preprocess(const ASource, AFileName: string; AProfile: TProfile): TPreprocessed;
var
  Run: TRun;
  Token: TToken;
begin
  Result := TPreprocessed.Create;
  try
    Result.Files.Add(AFileName);
    Result.Dialect := AProfile.Dialect;
    Run := TRun.Create(Result, AProfile);
    try
      Run.ProcessSource(ASource, 0);
      if Run.FStack.Count > 0 then
        Result.Report(0, 0, 0, 'conditional block is not closed');
    finally
      Run.Free;
    end;
    Token := Default(TToken);
    Token.Kind := tkEof;
    if Result.Tokens.Count > 0 then
    begin
      Token.Line := Result.Tokens.Last.EndLine;
      Token.EndLine := Token.Line;
      Token.Col := Result.Tokens.Last.EndCol;
      Token.EndCol := Token.Col;
      Token.Offset := Length(ASource) + 1;
    end;
    Result.Tokens.Add(Token);
  except
    Result.Free;
    raise;
  end;
end;

end.
