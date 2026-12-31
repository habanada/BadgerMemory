{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Refactorings as lists of text changes: the parameter list of a routine with its overrides and calls, and the units
// of a uses clause that nothing is taken from. Whatever cannot be changed with certainty is refused.
unit BadgerMemory.Refactor;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections, System.Generics.Defaults, BadgerMemory.Workspace,
  BadgerMemory.Features, BadgerMemory.Model, BadgerMemory.Lexer;

type
  // Replaces the text from one position up to another; positions are one based.
  TChange = record
    FileName: string;
    Line, Col, EndLine, EndCol: Integer;
    NewText: string;
  end;

  // The tokens of a file without comments and directives, and the text they come from.
  TCode = class
    Text: string;
    Items: TList<TToken>;
    constructor Create(const AText: string);
    destructor Destroy; override;
    function Is_(AIndex: Integer; const ASymbol: string): Boolean;
    function At(ALine, ACol: Integer): Integer;
    // The index of the bracket that closes the one at AOpen.
    function Closing(AOpen: Integer): Integer;
    // The text from the first token through the last one.
    function Source(AFirst, ALast: Integer): string;
  end;

  TParameter = record
    Modifier, Name, Kind, Default: string;
  end;

// The parameters between two tokens of a heading.
function Parameters(ACode: TCode; AFirst, ALast: Integer): TArray<TParameter>;
// The list in brackets as it is written; empty without parameters.
function Written(const AList: TArray<TParameter>; ADefaults: Boolean): string;

  // AValues holds "name=expression" for new parameters that calls have to pass.
  function ChangeSignature(AWorkspace: TWorkspace; AFeatures: TFeatures; const ATarget: TSymbolInfo;
    const AParameters: string; AValues: TStrings): TArray<TChange>;
  // The units of the file from which no name is taken; the changes remove them.
  function UnusedUnits(AWorkspace: TWorkspace; const AFile: string; out AUnits: TArray<string>): TArray<TChange>;
  // Writes the changes and keeps the encoding of every file.
  procedure ApplyChanges(const AChanges: TArray<TChange>);
  // One line before and after for every changed line.
  function Preview(const AChanges: TArray<TChange>): string;

implementation

uses
  System.StrUtils, System.IOUtils, System.Math, BadgerMemory.Preprocessor, BadgerMemory.Resolver,
  BadgerMemory.Dfm, BadgerMemory.Ast;

constructor TCode.Create(const AText: string);
begin
  inherited Create;
  Text := AText;
  Items := TList<TToken>.Create;
  var Lexer := TLexer.Create(AText, 0);
  try
    var Token := Lexer.Next;
    while Token.Kind <> tkEof do
    begin
      if not (Token.Kind in [tkComment, tkDirective]) then
        Items.Add(Token);
      Token := Lexer.Next;
    end;
  finally
    Lexer.Free;
  end;
end;

destructor TCode.Destroy;
begin
  Items.Free;
  inherited;
end;

function TCode.Is_(AIndex: Integer; const ASymbol: string): Boolean;
begin
  Result := (AIndex >= 0) and (AIndex < Items.Count) and Items[AIndex].IsSymbol(ASymbol);
end;

function TCode.At(ALine, ACol: Integer): Integer;
begin
  for var I := 0 to Items.Count - 1 do
    if (Items[I].Line = ALine) and (Items[I].Col = ACol) then
      Exit(I);
  Result := -1;
end;

function TCode.Closing(AOpen: Integer): Integer;
begin
  var Depth := 0;
  for var I := AOpen to Items.Count - 1 do
    if Is_(I, '(') or Is_(I, '[') then
      Inc(Depth)
    else if Is_(I, ')') or Is_(I, ']') then
    begin
      Dec(Depth);
      if Depth = 0 then
        Exit(I);
    end;
  raise EArgumentException.Create('a bracket is not closed');
end;

function TCode.Source(AFirst, ALast: Integer): string;
begin
  if ALast < AFirst then
    Exit('');
  Result := Copy(Text, Items[AFirst].Offset, Items[ALast].Offset + Length(Items[ALast].Text) - Items[AFirst].Offset);
end;

// The indices of the separators outside of brackets between two tokens, the end included.
function Parts(ACode: TCode; AFirst, ALast: Integer; const ASeparator: string): TArray<Integer>;
begin
  Result := nil;
  var Depth := 0;
  for var I := AFirst to ALast do
    if ACode.Is_(I, '(') or ACode.Is_(I, '[') or ACode.Is_(I, '<') and (ASeparator = ';') then
      Inc(Depth)
    else if ACode.Is_(I, ')') or ACode.Is_(I, ']') or ACode.Is_(I, '>') and (ASeparator = ';') then
      Dec(Depth)
    else if (Depth = 0) and ACode.Is_(I, ASeparator) then
      Result := Result + [I];
  Result := Result + [ALast + 1];
end;

function Parameters(ACode: TCode; AFirst, ALast: Integer): TArray<TParameter>;
var
  Item: TParameter;
  Names: TArray<string>;
  Start, I: Integer;
begin
  Result := nil;
  if ALast < AFirst then
    Exit;
  Start := AFirst;
  for var Stop in Parts(ACode, AFirst, ALast, ';') do
  begin
    Item := Default(TParameter);
    I := Start;
    if (I < Stop - 1) and MatchText(ACode.Items[I].Text, ['const', 'var', 'out']) and not ACode.Is_(I + 1, ':') and
      not ACode.Is_(I + 1, ',') then
    begin
      Item.Modifier := ACode.Items[I].Text;
      Inc(I);
    end;
    Names := nil;
    while I < Stop do
    begin
      if ACode.Items[I].Kind = tkIdentifier then
        Names := Names + [ACode.Items[I].Text];
      Inc(I);
      if not ACode.Is_(I, ',') then
        Break;
      Inc(I);
    end;
    if Names = nil then
      raise EArgumentException.Create('a parameter cannot be read: ' + ACode.Source(Start, Stop - 1));
    if ACode.Is_(I, ':') then
    begin
      Inc(I);
      var Last := Stop - 1;
      for var J := I to Stop - 1 do
        if ACode.Is_(J, '=') then
        begin
          Item.Default := ACode.Source(J + 1, Stop - 1);
          Last := J - 1;
          Break;
        end;
      Item.Kind := ACode.Source(I, Last);
    end;
    for var Name in Names do
    begin
      Item.Name := Name;
      Result := Result + [Item];
    end;
    Start := Stop + 1;
  end;
end;

function Written(const AList: TArray<TParameter>; ADefaults: Boolean): string;
begin
  Result := '';
  for var Item in AList do
  begin
    var Part := Item.Name;
    if Item.Modifier <> '' then
      Part := Item.Modifier + ' ' + Part;
    if Item.Kind <> '' then
      Part := Part + ': ' + Item.Kind;
    if ADefaults and (Item.Default <> '') then
      Part := Part + ' = ' + Item.Default;
    if Result <> '' then
      Result := Result + '; ';
    Result := Result + Part;
  end;
  if Result <> '' then
    Result := '(' + Result + ')';
end;

function IndexOfName(const AList: TArray<TParameter>; const AName: string): Integer;
begin
  for var I := 0 to High(AList) do
    if SameText(AList[I].Name, AName) then
      Exit(I);
  Result := -1;
end;

// Replaces the tokens AFirst through ALast; with ALast < AFirst the text is inserted behind the token ALast.
function Change(const AFile: string; ACode: TCode; AFirst, ALast: Integer; const AText: string): TChange;
begin
  Result.FileName := AFile;
  if ALast < AFirst then
  begin
    Result.Line := ACode.Items[ALast].Line;
    Result.Col := ACode.Items[ALast].Col + Length(ACode.Items[ALast].Text);
    Result.EndLine := Result.Line;
    Result.EndCol := Result.Col;
  end
  else
  begin
    Result.Line := ACode.Items[AFirst].Line;
    Result.Col := ACode.Items[AFirst].Col;
    Result.EndLine := ACode.Items[ALast].EndLine;
    Result.EndCol := ACode.Items[ALast].Col + Length(ACode.Items[ALast].Text);
  end;
  Result.NewText := AText;
end;

// The token of a heading in front of the name and its qualifiers, or -1 if the name is no heading.
function HeadingStart(ACode: TCode; AName: Integer): Integer;
begin
  var I := AName - 1;
  while ACode.Is_(I, '.') do
  begin
    Dec(I);
    // "TBox<T>.Run"
    if ACode.Is_(I, '>') then
    begin
      while (I > 0) and not ACode.Is_(I, '<') do
        Dec(I);
      Dec(I);
    end;
    Dec(I);
  end;
  if (I >= 0) and (ACode.Items[I].Keyword in [kwProcedure, kwFunction, kwConstructor, kwDestructor]) then
    Result := I
  else
    Result := -1;
end;

// Refuses if the body of the routine declared at the position uses one of the parameters that go away.
procedure CheckBody(AWorkspace: TWorkspace; const AFile: string; ACode: TCode; ALine: Integer;
  const AName: string; const ARemoved: TArray<string>);
begin
  if ARemoved = nil then
    Exit;
  var Model := AWorkspace.ModelOfFile(AFile);
  if Model = nil then
    Exit;
  for var Symbol in Model.Symbols do
    if Symbol.IsRoutine and SameText(Symbol.Name, AName) and (Symbol.Line = ALine) and (Symbol.ImplLine > 0) then
      for var I := 1 to ACode.Items.Count - 1 do
      begin
        var Token := ACode.Items[I];
        // The heading itself is rewritten.
        if (Token.Line <= Symbol.ImplLine) or (Token.Line > Symbol.ImplEndLine) or ACode.Is_(I - 1, '.') then
          Continue;
        if MatchText(Token.Text, ARemoved) then
          raise EArgumentException.CreateFmt('the parameter %s is used in %s(%d)', [Token.Text, AFile, Token.Line]);
      end;
end;

function ChangeSignature(AWorkspace: TWorkspace; AFeatures: TFeatures; const ATarget: TSymbolInfo;
  const AParameters: string; AValues: TStrings): TArray<TChange>;
var
  Codes: TObjectDictionary<string, TCode>;
  List: TList<TChange>;
  Old, New: TArray<TParameter>;

  function CodeOf(const AFile: string): TCode;
  begin
    if not Codes.TryGetValue(LowerCase(AFile), Result) then
    begin
      Result := TCode.Create(AWorkspace.TextOf(AFile));
      Codes.Add(LowerCase(AFile), Result);
    end;
  end;

  // The bracket of the parameters or arguments behind a name, -1 if there is none.
  function OpenBehind(ACode: TCode; AName: Integer): Integer;
  begin
    var I := AName + 1;
    if ACode.Is_(I, '<') then
    begin
      while (I < ACode.Items.Count) and not ACode.Is_(I, '>') do
        Inc(I);
      Inc(I);
    end;
    if ACode.Is_(I, '(') then
      Result := I
    else
      Result := -1;
  end;

  // The arguments of a call for the new parameters.
  function Arguments(ACode: TCode; AOpen: Integer; const APlace: string): string;
  var
    Given, Values: TArray<string>;
    Last: Integer;
  begin
    Given := nil;
    if AOpen >= 0 then
    begin
      var Close := ACode.Closing(AOpen);
      var Start := AOpen + 1;
      if Close > Start then
        for var Stop in Parts(ACode, Start, Close - 1, ',') do
        begin
          Given := Given + [ACode.Source(Start, Stop - 1)];
          Start := Stop + 1;
        end;
    end;
    if Length(Given) > Length(Old) then
      raise EArgumentException.Create('more arguments than parameters at ' + APlace);
    SetLength(Values, Length(New));
    Last := -1;
    for var I := 0 to High(New) do
    begin
      var From := IndexOfName(Old, New[I].Name);
      if (From >= 0) and (From < Length(Given)) then
      begin
        Values[I] := Given[From];
        Last := I;
        Continue;
      end;
      if From >= 0 then
        Values[I] := Old[From].Default
      else
        Values[I] := AValues.Values[New[I].Name];
      // A value that has to be passed, or one that differs from the new default.
      if (Values[I] <> '') and (Values[I] <> New[I].Default) then
        Last := I
      else if New[I].Default = '' then
        raise EArgumentException.CreateFmt('no value for the parameter %s at %s', [New[I].Name, APlace]);
      if Values[I] = '' then
        Values[I] := New[I].Default;
    end;
    SetLength(Values, Last + 1);
    Result := string.Join(', ', Values);
    if Result <> '' then
      Result := '(' + Result + ')';
  end;

var
  Locations: TArray<TLocation>;
begin
  if not MatchText(ATarget.Kind, ['method', 'constructor', 'routine']) then
    raise EArgumentException.CreateFmt('%s is a %s, not a routine', [ATarget.Name, ATarget.Kind]);
  var Declared := AWorkspace.ModelOfFile(ATarget.Declaration.FileName);
  if Declared <> nil then
    for var Symbol in Declared.Symbols do
      if Symbol.IsRoutine and (Symbol.Line = ATarget.Declaration.Line) and SameText(Symbol.Name, ATarget.Name) and
        (sfOverload in Symbol.Flags) then
        raise EArgumentException.Create('overloaded routines are not changed');
  // Every place that names the routine or an override of it.
  Locations := AFeatures.Rename(ATarget.Declaration.FileName, ATarget.Declaration.Line, ATarget.Declaration.Col,
    ATarget.Name + '_Probe');
  if AFeatures.FormsNaming(ATarget.Name, False) <> nil then
    raise EArgumentException.Create('a form names the routine as event handler');
  Codes := TObjectDictionary<string, TCode>.Create([doOwnsValues]);
  List := TList<TChange>.Create;
  try
    var Code := CodeOf(ATarget.Declaration.FileName);
    var Name := Code.At(ATarget.Declaration.Line, ATarget.Declaration.Col);
    if Name < 0 then
      raise EArgumentException.Create('the declaration cannot be read');
    var Open := OpenBehind(Code, Name);
    Old := nil;
    if Open >= 0 then
      Old := Parameters(Code, Open + 1, Code.Closing(Open) - 1);
    var Text := AParameters.Trim;
    if Text.StartsWith('(') and Text.EndsWith(')') then
      Text := Text.Substring(1, Text.Length - 2);
    var Given := TCode.Create(Text);
    try
      New := Parameters(Given, 0, Given.Items.Count - 1);
    finally
      Given.Free;
    end;
    var Removed: TArray<string> := nil;
    for var Item in Old do
      if IndexOfName(New, Item.Name) < 0 then
        Removed := Removed + [Item.Name];

    for var Location in Locations do
    begin
      Code := CodeOf(Location.FileName);
      Name := Code.At(Location.Line, Location.Col);
      var Place := Format('%s(%d,%d)', [Location.FileName, Location.Line, Location.Col]);
      if Name < 0 then
        raise EArgumentException.Create('cannot be changed: ' + Place);
      Open := OpenBehind(Code, Name);
      var Start := HeadingStart(Code, Name);
      if Start >= 0 then
      begin
        var Qualified := Code.Is_(Name - 1, '.');
        // An implementation may leave the parameters out.
        if Qualified and (Open < 0) and (Old <> nil) then
          Continue;
        var Declaring := SameText(Location.FileName, ATarget.Declaration.FileName) and
          (Location.Line = ATarget.Declaration.Line) or not Qualified and (ATarget.Kind <> 'routine');
        var NewText := Written(New, Declaring);
        if Open >= 0 then
          List.Add(Change(Location.FileName, Code, Open, Code.Closing(Open), NewText))
        else
          List.Add(Change(Location.FileName, Code, Name + 1, Name, NewText));
        if not Qualified then
          CheckBody(AWorkspace, Location.FileName, Code, Location.Line, ATarget.Name, Removed);
        Continue;
      end;
      // "inherited Name;" passes the parameters on by itself.
      if (Open < 0) and (Name > 0) and (Code.Items[Name - 1].Keyword = kwInherited) then
        Continue;
      if Open < 0 then
      begin
        var Head := Name - 1;
        while Code.Is_(Head, '.') do
          Dec(Head, 2);
        var Statement := (Code.Is_(Name + 1, ';') or (Name + 1 < Code.Items.Count) and
          (Code.Items[Name + 1].Keyword in [kwEnd, kwElse])) and (Head >= 0) and (Code.Is_(Head, ';') or
          (Code.Items[Head].Keyword in [kwBegin, kwThen, kwDo, kwElse, kwTry, kwRepeat]));
        // Anywhere else the name may stand for the routine itself, as in "OnClick := Run".
        if not Statement and ((Old <> nil) or (Arguments(Code, -1, Place) <> '')) then
          raise EArgumentException.Create('the routine is taken as a value or called without brackets at ' + Place);
      end;
      var Passed := Arguments(Code, Open, Place);
      if Open >= 0 then
        List.Add(Change(Location.FileName, Code, Open, Code.Closing(Open), Passed))
      else if Passed <> '' then
        List.Add(Change(Location.FileName, Code, Name + 1, Name, Passed));
    end;
    Result := List.ToArray;
  finally
    List.Free;
    Codes.Free;
  end;
end;

// Whether a unit can matter without any of its names being written.
function ActsByItself(AWorkspace: TWorkspace; const APath: string): Boolean;
begin
  var Model := AWorkspace.ModelOfFile(APath);
  // A compiled unit does not show what it does when the program starts.
  if (Model = nil) or ContainsText(APath, '\BadgerMemory\dcu\') then
    Exit(True);
  // Drivers and providers announce themselves; linked objects and resources are part of the program.
  var Name := ChangeFileExt(ExtractFileName(APath), '');
  if StartsText('FireDAC.', Name) then
    Exit(True);
  var Source := AWorkspace.TextOf(APath);
  if ContainsText(Source, '{$L ') or ContainsText(Source, '{$LINK') or ContainsText(Source, '{$R ') or
    ContainsText(Source, 'RegisterClass') then
    Exit(True);
  for var Symbol in Model.Symbols do
    if (Symbol.Kind in [skHelper, skOperator]) then
      Exit(True);
  var Code := TCode.Create(AWorkspace.TextOf(APath));
  try
    for var Token in Code.Items do
      if Token.Keyword = kwInitialization then
        Exit(True);
  finally
    Code.Free;
  end;
  Result := False;
end;

function UnusedUnits(AWorkspace: TWorkspace; const AFile: string; out AUnits: TArray<string>): TArray<TChange>;
var
  Used: TDictionary<string, Boolean>;
  List: TList<TChange>;
  Unknown: string;
begin
  AUnits := nil;
  var Model := AWorkspace.ModelWithTree(AFile);
  if Model = nil then
    raise EArgumentException.Create('the file cannot be read');
  if Model.Parsed.Source.Diagnostics.Count > 0 then
    raise EArgumentException.Create('the file has syntax errors');
  var Text := AWorkspace.TextOf(AFile);
  // Only one branch of a conditional block is read; the others may need a unit.
  if ContainsText(Text, '{$IF') then
    raise EArgumentException.Create('the file has conditional directives');
  Used := TDictionary<string, Boolean>.Create;
  List := TList<TChange>.Create;
  var Resolver := TResolver.Create(AWorkspace);
  var Code := TCode.Create(Text);
  try
    Unknown := '';
    Resolver.OnUnresolved :=
      procedure(ANode: TNode)
      begin
        if Unknown = '' then
          Unknown := Format('%s (line %d)', [ANode.Name, ANode.Line]);
      end;
    Resolver.Walk(Model,
      procedure(const AItem: TOccurrence)
      begin
        if (AItem.Symbol.Owner <> nil) and (AItem.Symbol.Kind <> skUnit) then
          Used.AddOrSetValue(LowerCase(AItem.Symbol.Owner.FileName), True);
      end);
    if Unknown <> '' then
      raise EArgumentException.Create('a name has no declaration: ' + Unknown);
    var Form := '';
    var FormFile := ChangeFileExt(AFile, '.dfm');
    if TFile.Exists(FormFile) then
      Form := ReadSourceFile(FormFile);
    var I := 0;
    while I < Code.Items.Count do
    begin
      if Code.Items[I].Keyword <> kwUses then
      begin
        Inc(I);
        Continue;
      end;
      var Clause := I;
      var First: TArray<Integer> := nil;
      var Last: TArray<Integer> := nil;
      var Drop: TArray<Boolean> := nil;
      Inc(I);
      while I < Code.Items.Count do
      begin
        First := First + [I];
        var Name := Code.Items[I].Text;
        while Code.Is_(I + 1, '.') do
        begin
          Inc(I, 2);
          Name := Name + '.' + Code.Items[I].Text;
        end;
        Last := Last + [I];
        var Path := AWorkspace.FileOfUnit(Name);
        var Away := (Path <> '') and not Used.ContainsKey(LowerCase(Path)) and not ActsByItself(AWorkspace, Path);
        // The components of a form need their units although the code may not name them.
        if Away and (Form <> '') then
          for var Symbol in AWorkspace.ModelOfFile(Path).Symbols do
            if (Symbol.Kind = skClass) and ContainsText(Form, ': ' + Symbol.Name) then
              Away := False;
        Drop := Drop + [Away];
        if Away then
          AUnits := AUnits + [Name];
        Inc(I);
        if not Code.Is_(I, ',') then
          Break;
        Inc(I);
      end;
      if not Code.Is_(I, ';') then
        Continue;
      var Kept: TArray<string> := nil;
      for var K := 0 to High(First) do
        if not Drop[K] then
          Kept := Kept + [Code.Source(First[K], Last[K])];
      if Length(Kept) = Length(First) then
        Continue;
      if Kept = nil then
        List.Add(Change(AFile, Code, Clause, I, ''))
      else
        // Unit by unit, so that the layout of the clause stays.
        for var K := High(First) downto 0 do
          if Drop[K] then
          begin
            var Before := False;
            for var J := 0 to K - 1 do
              Before := Before or not Drop[J];
            if Before then
              List.Add(Change(AFile, Code, First[K] - 1, Last[K], ''))
            else
              begin
              // Up to the next unit, so that no blank stays behind.
              var Cut := Change(AFile, Code, First[K], First[K], '');
              Cut.EndLine := Code.Items[First[K + 1]].Line;
              Cut.EndCol := Code.Items[First[K + 1]].Col;
              List.Add(Cut);
            end;
          end;
    end;
    Result := List.ToArray;
  finally
    Code.Free;
    Resolver.Free;
    List.Free;
    Used.Free;
  end;
end;

// The position of a line and column in a text.
function OffsetOf(const AText: string; ALine, ACol: Integer): Integer;
begin
  Result := 1;
  for var Line := 2 to ALine do
    Result := PosEx(#10, AText, Result) + 1;
  Inc(Result, ACol - 1);
end;

function Applied(const AText: string; AChanges: TList<TChange>): string;
begin
  // From the back, so that the positions in front stay valid.
  AChanges.Sort(TComparer<TChange>.Construct(
    function(const ALeft, ARight: TChange): Integer
    begin
      Result := ARight.Line - ALeft.Line;
      if Result = 0 then
        Result := ARight.Col - ALeft.Col;
    end));
  Result := AText;
  for var Item in AChanges do
  begin
    var From := OffsetOf(AText, Item.Line, Item.Col);
    var Upto := OffsetOf(AText, Item.EndLine, Item.EndCol);
    Result := Copy(Result, 1, From - 1) + Item.NewText + Copy(Result, Upto, MaxInt);
  end;
end;

function ByFile(const AChanges: TArray<TChange>): TObjectDictionary<string, TList<TChange>>;
begin
  Result := TObjectDictionary<string, TList<TChange>>.Create([doOwnsValues]);
  for var Item in AChanges do
  begin
    var List: TList<TChange>;
    if not Result.TryGetValue(Item.FileName, List) then
    begin
      List := TList<TChange>.Create;
      Result.Add(Item.FileName, List);
    end;
    List.Add(Item);
  end;
end;

procedure ApplyChanges(const AChanges: TArray<TChange>);
begin
  var Files := ByFile(AChanges);
  try
    for var Pair in Files do
    begin
      var Bytes := TFile.ReadAllBytes(Pair.Key);
      var Encoding: TEncoding := nil;
      var Skip := TEncoding.GetBufferEncoding(Bytes, Encoding, TEncoding.UTF8);
      var Text: string;
      try
        Text := Encoding.GetString(Bytes, Skip, Length(Bytes) - Skip);
        if (Text = '') and (Length(Bytes) > Skip) then
          raise EEncodingError.Create('no UTF-8');
      except
        on EEncodingError do
        begin
          Encoding := TEncoding.ANSI;
          Text := Encoding.GetString(Bytes);
          Skip := 0;
        end;
      end;
      var Output := Encoding.GetBytes(Applied(Text, Pair.Value));
      if Skip > 0 then
        Output := Encoding.GetPreamble + Output;
      TFile.WriteAllBytes(Pair.Key, Output);
    end;
  finally
    Files.Free;
  end;
end;

function Preview(const AChanges: TArray<TChange>): string;
begin
  var Output := TStringBuilder.Create;
  var Files := ByFile(AChanges);
  var Lines := TStringList.Create;
  try
    for var Pair in Files do
    begin
      Lines.Text := ReadSourceFile(Pair.Key);
      for var Item in Pair.Value do
      begin
        var Before := Lines[Item.Line - 1];
        var After := Copy(Before, 1, Item.Col - 1) + Item.NewText + Copy(Lines[Item.EndLine - 1], Item.EndCol, MaxInt);
        Output.AppendLine(Format('%s(%d)', [Pair.Key, Item.Line]));
        Output.AppendLine('  - ' + Before.Trim);
        Output.AppendLine('  + ' + After.Trim);
      end;
    end;
    Result := Output.ToString;
  finally
    Lines.Free;
    Files.Free;
    Output.Free;
  end;
end;

end.
