{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Turns Delphi and FreePascal source text into tokens. Comments and directives are tokens of their own, so the
// preprocessor and tools that need documentation comments see them.
unit BadgerMemory.Lexer;

interface

uses
  System.SysUtils, System.Generics.Collections;

type
  TTokenKind = (tkEof, tkIdentifier, tkNumber, tkString, tkSymbol, tkComment, tkDirective, tkUnknown);

  // Reserved words. Contextual words (virtual, read, operator, ...) stay plain identifiers.
  TKeyword = (kwNone, kwAnd, kwArray, kwAs, kwAsm, kwBegin, kwCase, kwClass, kwConst, kwConstructor, kwDestructor,
    kwDispinterface, kwDiv, kwDo, kwDownto, kwElse, kwEnd, kwExcept, kwExports, kwFile, kwFinalization, kwFinally,
    kwFor, kwFunction, kwGoto, kwIf, kwImplementation, kwIn, kwInherited, kwInitialization, kwInline, kwInterface,
    kwIs, kwLabel, kwLibrary, kwMod, kwNil, kwNot, kwObject, kwOf, kwOr, kwOut, kwPacked, kwProcedure, kwProgram,
    kwProperty, kwRaise, kwRecord, kwRepeat, kwResourcestring, kwSet, kwShl, kwShr, kwString, kwThen, kwThreadvar,
    kwTo, kwTry, kwType, kwUnit, kwUntil, kwUses, kwVar, kwWhile, kwWith, kwXor);

  TToken = record
    Kind: TTokenKind;
    Keyword: TKeyword;
    Text: string;
    Line: Integer;
    Col: Integer;
    EndLine: Integer;
    EndCol: Integer;
    FileIndex: Integer;
    Offset: Integer;    // one-based position in the source of the file
    function Is_(const AWord: string): Boolean; inline;
    function IsSymbol(const ASymbol: string): Boolean; inline;
  end;

  TLexer = class
  private
    FSource: string;
    FLength: Integer;
    FPos: Integer;
    FLine: Integer;
    FLineStart: Integer;
    FFileIndex: Integer;
    FNestedComments: Boolean;
    function At(AOffset: Integer): Char; inline;
    procedure Advance; inline;
    procedure AdvanceBy(ACount: Integer);
    procedure ScanString;
    procedure ScanNumber;
    procedure ScanBraceComment(out AClosed: Boolean);
    procedure ScanStarComment(out AClosed: Boolean);
  public
    constructor Create(const ASource: string; AFileIndex: Integer = 0);
    function Next: TToken;
    // FreePascal allows comments inside comments of the same kind in its own modes.
    property NestedComments: Boolean read FNestedComments write FNestedComments;
  end;

function KeywordOf(const AText: string): TKeyword;
function IsReservedWord(const AText: string): Boolean;

implementation

uses
  System.Character;

var
  Keywords: TDictionary<string, TKeyword>;

const
  KeywordTexts: array[TKeyword] of string = ('', 'and', 'array', 'as', 'asm', 'begin', 'case', 'class', 'const',
    'constructor', 'destructor', 'dispinterface', 'div', 'do', 'downto', 'else', 'end', 'except', 'exports', 'file',
    'finalization', 'finally', 'for', 'function', 'goto', 'if', 'implementation', 'in', 'inherited', 'initialization',
    'inline', 'interface', 'is', 'label', 'library', 'mod', 'nil', 'not', 'object', 'of', 'or', 'out', 'packed',
    'procedure', 'program', 'property', 'raise', 'record', 'repeat', 'resourcestring', 'set', 'shl', 'shr', 'string',
    'then', 'threadvar', 'to', 'try', 'type', 'unit', 'until', 'uses', 'var', 'while', 'with', 'xor');

function KeywordOf(const AText: string): TKeyword;
begin
  // No reserved word is longer than "initialization".
  if (Length(AText) < 2) or (Length(AText) > 14) or not Keywords.TryGetValue(LowerCase(AText), Result) then
    Result := kwNone;
end;

function IsReservedWord(const AText: string): Boolean;
var
  Keyword: TKeyword;
begin
  Keyword := KeywordOf(AText);
  // "out" is only reserved as a parameter modifier.
  Result := (Keyword <> kwNone) and (Keyword <> kwOut);
end;

function TToken.Is_(const AWord: string): Boolean;
begin
  Result := (Kind = tkIdentifier) and SameText(Text, AWord);
end;

function TToken.IsSymbol(const ASymbol: string): Boolean;
begin
  Result := (Kind = tkSymbol) and (Text = ASymbol);
end;

constructor TLexer.Create(const ASource: string; AFileIndex: Integer);
begin
  inherited Create;
  FSource := ASource;
  FLength := Length(ASource);
  FPos := 1;
  FLine := 1;
  FLineStart := 1;
  FFileIndex := AFileIndex;
end;

function TLexer.At(AOffset: Integer): Char;
begin
  if FPos + AOffset <= FLength then
    Result := FSource[FPos + AOffset]
  else
    Result := #0;
end;

procedure TLexer.Advance;
begin
  if At(0) = #10 then
  begin
    Inc(FLine);
    FLineStart := FPos + 1;
  end
  else if (At(0) = #13) and (At(1) <> #10) then
  begin
    Inc(FLine);
    FLineStart := FPos + 1;
  end;
  Inc(FPos);
end;

procedure TLexer.AdvanceBy(ACount: Integer);
var
  I: Integer;
begin
  for I := 1 to ACount do
    if FPos <= FLength then
      Advance;
end;

procedure TLexer.ScanString;
var
  Quotes: Integer;
begin
  Quotes := 0;
  while At(Quotes) = '''' do
    Inc(Quotes);
  // A text block opens with an odd number of at least three quotes at the end of a line and ends with the same.
  if (Quotes >= 3) and Odd(Quotes) and CharInSet(At(Quotes), [#13, #10]) then
  begin
    AdvanceBy(Quotes);
    while FPos <= FLength do
    begin
      var Found := 0;
      while (Found < Quotes) and (At(Found) = '''') do
        Inc(Found);
      if Found = Quotes then
      begin
        AdvanceBy(Quotes);
        Exit;
      end;
      Advance;
    end;
    Exit;
  end;
  Advance;
  while (FPos <= FLength) and not CharInSet(At(0), [#10, #13]) do
  begin
    if At(0) = '''' then
    begin
      Advance;
      if At(0) <> '''' then
        Exit;
    end;
    Advance;
  end;
end;

procedure TLexer.ScanNumber;
begin
  if At(0) = '$' then
  begin
    Advance;
    while CharInSet(At(0), ['0'..'9', 'a'..'f', 'A'..'F', '_']) do
      Advance;
  end
  else if At(0) = '%' then
  begin
    Advance;
    while CharInSet(At(0), ['0', '1', '_']) do
      Advance;
  end
  else if At(0) = '&' then
  begin
    // FreePascal octal literal.
    Advance;
    while CharInSet(At(0), ['0'..'7', '_']) do
      Advance;
  end
  else
  begin
    while CharInSet(At(0), ['0'..'9', '_']) do
      Advance;
    if (At(0) = '.') and CharInSet(At(1), ['0'..'9']) then
    begin
      Advance;
      while CharInSet(At(0), ['0'..'9', '_']) do
        Advance;
    end;
    if CharInSet(At(0), ['e', 'E']) and (CharInSet(At(1), ['0'..'9']) or
      (CharInSet(At(1), ['+', '-']) and CharInSet(At(2), ['0'..'9']))) then
    begin
      AdvanceBy(2);
      while CharInSet(At(0), ['0'..'9']) do
        Advance;
    end;
  end;
end;

procedure TLexer.ScanBraceComment(out AClosed: Boolean);
var
  Depth: Integer;
begin
  Depth := 0;
  while FPos <= FLength do
  begin
    if At(0) = '{' then
    begin
      if (Depth = 0) or FNestedComments then
        Inc(Depth);
    end
    else if At(0) = '}' then
    begin
      Dec(Depth);
      if Depth = 0 then
      begin
        Advance;
        AClosed := True;
        Exit;
      end;
    end;
    Advance;
  end;
  AClosed := False;
end;

procedure TLexer.ScanStarComment(out AClosed: Boolean);
var
  Depth: Integer;
begin
  Depth := 1;
  AdvanceBy(2);
  while FPos <= FLength do
  begin
    if (At(0) = '*') and (At(1) = ')') then
    begin
      AdvanceBy(2);
      Dec(Depth);
      if Depth = 0 then
      begin
        AClosed := True;
        Exit;
      end;
    end
    else if FNestedComments and (At(0) = '(') and (At(1) = '*') then
    begin
      AdvanceBy(2);
      Inc(Depth);
    end
    else
      Advance;
  end;
  AClosed := False;
end;

function TLexer.Next: TToken;
var
  C: Char;
  Start: Integer;
  Closed: Boolean;
begin
  while (FPos <= FLength) and (At(0) <= ' ') do
    Advance;
  Result := Default(TToken);
  Result.FileIndex := FFileIndex;
  Result.Line := FLine;
  Result.Col := FPos - FLineStart + 1;
  Result.Offset := FPos;
  Result.EndLine := FLine;
  Result.EndCol := Result.Col;
  if FPos > FLength then
  begin
    Result.Kind := tkEof;
    Exit;
  end;
  Start := FPos;
  C := At(0);
  if C.IsLetter or (C = '_') then
  begin
    while At(0).IsLetterOrDigit or (At(0) = '_') do
      Advance;
    Result.Kind := tkIdentifier;
  end
  else if (C = '&') and (At(1).IsLetter or (At(1) = '_')) then
  begin
    // An escaped identifier is never a reserved word; its text keeps the "&".
    Advance;
    while At(0).IsLetterOrDigit or (At(0) = '_') do
      Advance;
    Result.Kind := tkIdentifier;
  end
  else if CharInSet(C, ['0'..'9']) or ((C = '$') and CharInSet(At(1), ['0'..'9', 'a'..'f', 'A'..'F'])) or
    ((C = '%') and CharInSet(At(1), ['0', '1'])) or ((C = '&') and CharInSet(At(1), ['0'..'7'])) then
  begin
    ScanNumber;
    Result.Kind := tkNumber;
  end
  else if (C = '''') or (C = '#') then
  begin
    // Adjacent quoted parts and character codes form one literal: 'a'#13#10'b'.
    repeat
      if At(0) = '''' then
        ScanString
      else
      begin
        Advance;
        if At(0) = '$' then
          Advance;
        while CharInSet(At(0), ['0'..'9', 'a'..'f', 'A'..'F']) do
          Advance;
      end;
    until not CharInSet(At(0), ['''', '#']);
    Result.Kind := tkString;
  end
  else if C = '{' then
  begin
    if At(1) = '$' then
      Result.Kind := tkDirective
    else
      Result.Kind := tkComment;
    ScanBraceComment(Closed);
    if not Closed then
      Result.Kind := tkUnknown;
  end
  else if (C = '(') and (At(1) = '*') then
  begin
    if At(2) = '$' then
      Result.Kind := tkDirective
    else
      Result.Kind := tkComment;
    ScanStarComment(Closed);
    if not Closed then
      Result.Kind := tkUnknown;
  end
  else if (C = '/') and (At(1) = '/') then
  begin
    while (FPos <= FLength) and not CharInSet(At(0), [#10, #13]) do
      Advance;
    Result.Kind := tkComment;
  end
  else if C = '`' then
  begin
    // A multiline literal of FreePascal trunk.
    Advance;
    while (FPos <= FLength) and (At(0) <> '`') do
      Advance;
    if At(0) = '`' then
      Advance;
    Result.Kind := tkString;
  end
  else if C = '"' then
  begin
    // Only inline assembly writes double quotes.
    Advance;
    while (FPos <= FLength) and not CharInSet(At(0), ['"', #10, #13]) do
      Advance;
    if At(0) = '"' then
      Advance;
    Result.Kind := tkString;
  end
  else
  begin
    Result.Kind := tkSymbol;
    if ((C = ':') and (At(1) = '=')) or ((C = '<') and CharInSet(At(1), ['=', '>', '<'])) or
      ((C = '>') and CharInSet(At(1), ['=', '<'])) or ((C = '.') and (At(1) = '.')) or
      (CharInSet(C, ['+', '-', '*', '/']) and (At(1) = '=')) or ((C = '*') and (At(1) = '*')) then
      AdvanceBy(2)
    else if (C = '(') and (At(1) = '.') then
    begin
      // "(." and ".)" are alternative spellings of "[" and "]".
      AdvanceBy(2);
      Result.Text := '[';
    end
    else if (C = '.') and (At(1) = ')') then
    begin
      AdvanceBy(2);
      Result.Text := ']';
    end
    else
      Advance;
  end;
  if Result.Text = '' then
    Result.Text := Copy(FSource, Start, FPos - Start);
  Result.EndLine := FLine;
  Result.EndCol := FPos - FLineStart + 1;
  if Result.Kind = tkIdentifier then
    Result.Keyword := KeywordOf(Result.Text);
end;

procedure BuildKeywords;
var
  Keyword: TKeyword;
begin
  Keywords := TDictionary<string, TKeyword>.Create;
  for Keyword := Succ(kwNone) to High(TKeyword) do
    Keywords.Add(KeywordTexts[Keyword], Keyword);
end;

initialization
  BuildKeywords;

finalization
  Keywords.Free;

end.
