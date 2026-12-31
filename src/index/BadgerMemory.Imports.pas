{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Names without a declaration that a unit in the interface of which they are declared would explain, and the change
// of the uses clause that adds it.
unit BadgerMemory.Imports;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections, System.Generics.Defaults, BadgerMemory.Workspace,
  BadgerMemory.Model;

type
  // Replaces the text from one position up to another; positions are one based.
  TImportEdit = record
    Line, Col, EndLine, EndCol: Integer;
    NewText: string;
  end;

  TMissingName = record
    Name: string;
    Line, Col, Len: Integer;
    InInterface: Boolean;       // used in the interface section
    Member: Boolean;            // behind a dot: only a helper can explain it
    Generic: Boolean;           // written with type arguments
  end;

  TNameIndex = TObjectDictionary<string, TList<string>>;

  TImports = class
  private
    FWorkspace: TWorkspace;
    // Declared names, lower case, to the files that may declare them: of the project and of everything else.
    FProject, FLibrary: TNameIndex;
    FProjectGeneration: Integer;
    FFile: string;
    FGeneration: Integer;
    FMissing: TArray<TMissingName>;
    procedure Index(AIndex: TNameIndex; const AFile: string);
    function InProject(const AFile: string): Boolean;
    procedure Prepare;
    function Named(const AUses: TArray<string>; const AFile: string): Boolean;
  public
    constructor Create(AWorkspace: TWorkspace);
    destructor Destroy; override;
    // Every name of the file that leads to no declaration.
    function Unresolved(const AFile: string): TArray<TMissingName>;
    // Units that declare the name and can be added, the most likely first.
    function UnitsFor(const AFile: string; const AName: TMissingName): TArray<string>;
    // The changes that make the unit available in the section where the name is used.
    function Edits(const AFile, AUnit: string; AInInterface: Boolean): TArray<TImportEdit>;
  end;

implementation

uses
  System.StrUtils, System.IOUtils, BadgerMemory.Ast, BadgerMemory.Lexer, BadgerMemory.Resolver,
  BadgerMemory.Preprocessor, BadgerMemory.Dfm;

const
  MaxUnits = 8;
  MaxLine = 120;

constructor TImports.Create(AWorkspace: TWorkspace);
begin
  inherited Create;
  FWorkspace := AWorkspace;
  FGeneration := -1;
end;

destructor TImports.Destroy;
begin
  FProject.Free;
  FLibrary.Free;
  inherited;
end;

// The tokens of a text without comments and directives.
function CodeTokens(const AText: string; AInterfaceOnly: Boolean): TList<TToken>;
var
  Lexer: TLexer;
  Token: TToken;
begin
  Result := TList<TToken>.Create;
  Lexer := TLexer.Create(AText, 0);
  try
    repeat
      Token := Lexer.Next;
      if AInterfaceOnly and (Token.Keyword = kwImplementation) then
        Break;
      if not (Token.Kind in [tkComment, tkDirective, tkEof]) then
        Result.Add(Token);
    until Token.Kind = tkEof;
  finally
    Lexer.Free;
  end;
end;

function TImports.InProject(const AFile: string): Boolean;
begin
  for var Root in FWorkspace.Settings.Roots do
    if AFile.StartsWith(Root, True) then
      Exit(True);
  Result := False;
end;

// Notes the names that look declared; whether they are is checked against the model of the unit.
procedure TImports.Index(AIndex: TNameIndex; const AFile: string);
var
  Tokens: TList<TToken>;
  I, J, Depth: Integer;
  Enumeration: Boolean;

  function Symbol(AAt: Integer; const AText: string): Boolean;
  begin
    Result := (AAt >= 0) and (AAt < Tokens.Count) and Tokens[AAt].IsSymbol(AText);
  end;

  procedure Note(const AName: string);
  var
    Files: TList<string>;
  begin
    if not AIndex.TryGetValue(LowerCase(AName), Files) then
    begin
      Files := TList<string>.Create;
      AIndex.Add(LowerCase(AName), Files);
    end;
    if (Files.Count = 0) or (Files.Last <> AFile) then
      Files.Add(AFile);
  end;

begin
  var Text := '';
  try
    Text := FWorkspace.TextOf(AFile);
  except
    on E: Exception do
      Exit;
  end;
  Tokens := CodeTokens(Text, True);
  try
    Enumeration := False;
    for I := 0 to Tokens.Count - 1 do
    begin
      if Enumeration then
        Enumeration := not Symbol(I, ')')
      else if Symbol(I, '(') and Symbol(I - 1, '=') then
        Enumeration := True;
      if (Tokens[I].Kind <> tkIdentifier) or (Tokens[I].Keyword <> kwNone) then
        Continue;
      // Behind the type arguments of "TList<T> =".
      J := I + 1;
      if Symbol(J, '<') then
      begin
        Depth := 0;
        repeat
          if Symbol(J, '<') then
            Inc(Depth)
          else if Symbol(J, '>') then
            Dec(Depth);
          Inc(J);
        until (Depth = 0) or (J >= Tokens.Count);
      end;
      if Enumeration or Symbol(J, '=') or Symbol(J, ':') or Symbol(J, ',') or
        (I > 0) and (Tokens[I - 1].Keyword in [kwProcedure, kwFunction]) then
        Note(Tokens[I].Text);
    end;
  finally
    Tokens.Free;
  end;
end;

procedure TImports.Prepare;
begin
  var Library_ := FLibrary = nil;
  if not Library_ and (FProjectGeneration = FWorkspace.Generation) then
    Exit;
  if Library_ then
    FLibrary := TNameIndex.Create([doOwnsValues]);
  FProject.Free;
  FProject := TNameIndex.Create([doOwnsValues]);
  for var Item in FWorkspace.SourceUnits do
    if InProject(Item) then
      Index(FProject, Item)
    else if Library_ then
      Index(FLibrary, Item);
  FProjectGeneration := FWorkspace.Generation;
end;

// Whether a unit file is one of those a uses clause names.
function TImports.Named(const AUses: TArray<string>; const AFile: string): Boolean;
begin
  for var Item in AUses do
    if SameText(FWorkspace.FileOfUnit(Item), AFile) then
      Exit(True);
  Result := False;
end;

function TImports.Unresolved(const AFile: string): TArray<TMissingName>;
var
  Resolver: TResolver;
  List: TList<TMissingName>;
  Implementation_: Integer;
begin
  if SameText(AFile, FFile) and (FGeneration = FWorkspace.Generation) then
    Exit(FMissing);
  Result := nil;
  if IsFormFile(AFile) then
    Exit;
  var Model := FWorkspace.ModelWithTree(AFile);
  if Model = nil then
    Exit;
  Implementation_ := 0;
  var Root := Model.Parsed.Root;
  for var I := 0 to Root.Count - 1 do
    if Root[I].Kind = nkImplementationSection then
      Implementation_ := Root[I].Line;
  List := TList<TMissingName>.Create;
  Resolver := TResolver.Create(FWorkspace);
  try
    Resolver.OnUnresolved :=
      procedure(ANode: TNode)
      var
        Found: TMissingName;
      begin
        if (ANode.FileIndex <> 0) or (ANode.Name = '') or (Pos('.', ANode.Name) > 0) then
          Exit;
        Found.Member := ANode.Kind = nkMember;
        Found.Name := ANode.Name;
        Found.Line := ANode.Line;
        Found.Col := ANode.Col;
        Found.Len := Length(ANode.Name);
        Found.InInterface := ANode.Line < Implementation_;
        List.Add(Found);
      end;
    Resolver.OnUnknownMember := Resolver.OnUnresolved;
    // The interface section cannot see a unit that only the implementation uses, although the name is found.
    Resolver.Walk(Model,
      procedure(const AItem: TOccurrence)
      var
        Found: TMissingName;
        Owner: TUnitModel;
      begin
        Owner := AItem.Symbol.Owner;
        if (AItem.FileIndex <> 0) or (AItem.Line >= Implementation_) or (Owner = Model) or
          (AItem.Symbol.Parent <> Owner.UnitSymbol) or Named(Model.UsesInterface, Owner.FileName) or
          not Named(Model.UsesImplementation, Owner.FileName) then
          Exit;
        Found.Member := False;
        Found.Name := AItem.Symbol.Name;
        Found.Line := AItem.Line;
        Found.Col := AItem.Col;
        Found.Len := AItem.Len;
        Found.InInterface := True;
        List.Add(Found);
      end);
    FMissing := List.ToArray;
    var Text := TStringList.Create;
    try
      Text.Text := FWorkspace.TextOf(AFile);
      for var I := 0 to High(FMissing) do
        FMissing[I].Generic := (FMissing[I].Line <= Text.Count) and Text[FMissing[I].Line - 1].Substring(
          FMissing[I].Col - 1 + FMissing[I].Len).TrimLeft.StartsWith('<') and
          not Text[FMissing[I].Line - 1].Substring(FMissing[I].Col - 1 + FMissing[I].Len).TrimLeft.StartsWith('<>');
    finally
      Text.Free;
    end;
    FFile := AFile;
    FGeneration := FWorkspace.Generation;
    Result := FMissing;
  finally
    Resolver.Free;
    List.Free;
  end;
end;

// The first part of a dotted unit name: "Vcl" of "Vcl.Forms".
function Family(const AUnit: string): string;
begin
  var Dot := Pos('.', AUnit);
  if Dot = 0 then
    Result := ''
  else
    Result := LowerCase(Copy(AUnit, 1, Dot - 1));
end;

// A member needs a helper of the unit that has it; any other name stands in the interface itself.
function Declares(AModel: TUnitModel; const AName: TMissingName): Boolean;
begin
  if not AName.Member then
  begin
    var List := AModel.Interface_.Named(AName.Name);
    if List <> nil then
      for var Item in List do
        // A generic routine can be called without type arguments, a generic type cannot be named so.
        if Item.IsRoutine or ((Item.GenericParams <> nil) = AName.Generic) then
          Exit(True);
    Exit(False);
  end;
  for var Item in AModel.Symbols do
    if (Item.Kind = skHelper) and (Item.FindMember(AName.Name) <> nil) then
      Exit(True);
  Result := False;
end;

function TImports.UnitsFor(const AFile: string; const AName: TMissingName): TArray<string>;
type
  TOffer = record
    Name: string;
    Score: Integer;
  end;
var
  Offers: TList<TOffer>;
  Used: TDictionary<string, Boolean>;
  Families: TDictionary<string, Boolean>;
  Files: TList<string>;
  Offer: TOffer;
begin
  Result := nil;
  var Model := FWorkspace.ModelOfFile(AFile);
  if Model = nil then
    Exit;
  Prepare;
  Offers := TList<TOffer>.Create;
  Used := TDictionary<string, Boolean>.Create;
  Families := TDictionary<string, Boolean>.Create;
  try
    var Visible := Model.UsesInterface;
    if not AName.InInterface then
      Visible := Visible + Model.UsesImplementation;
    for var Item in Model.UsesInterface + Model.UsesImplementation do
      Families.AddOrSetValue(Family(Item), True);
    for var Item in Visible do
      Used.AddOrSetValue(LowerCase(FWorkspace.FileOfUnit(Item)), True);
    var Windows := StartsText('Win', FWorkspace.Settings.Platform) or (FWorkspace.Settings.Platform = '');
    for var IndexOfSet := 0 to 1 do
    begin
      var Set_ := FProject;
      if IndexOfSet = 1 then
        Set_ := FLibrary;
      if not Set_.TryGetValue(LowerCase(AName.Name), Files) then
        Continue;
      for var Path in Files do
      begin
        if SameText(Path, AFile) or Used.ContainsKey(LowerCase(Path)) then
          Continue;
        var Name := ChangeFileExt(ExtractFileName(Path), '');
        var Head := Family(Name);
        if Windows and MatchStr(Head, ['posix', 'androidapi', 'iosapi', 'macapi', 'linuxapi']) then
          Continue;
        var Other := FWorkspace.ModelOfFile(Path);
        if (Other = nil) or not Declares(Other, AName) then
          Continue;
        // A unit that uses this one in its interface cannot be used in this interface.
        if AName.InInterface and MatchText(Model.Name, Other.UsesInterface) then
          Continue;
        Offer.Name := Other.Name;
        if IndexOfSet = 0 then
          Offer.Score := 0
        else if (Head <> '') and Families.ContainsKey(Head) then
          Offer.Score := 1
        else if Head = 'system' then
          Offer.Score := 2
        else
          Offer.Score := 3;
        // One framework per form.
        if (Head = 'fmx') and Families.ContainsKey('vcl') or (Head = 'vcl') and Families.ContainsKey('fmx') then
          Offer.Score := 5;
        Offers.Add(Offer);
      end;
    end;
    Offers.Sort(TComparer<TOffer>.Construct(
      function(const ALeft, ARight: TOffer): Integer
      begin
        Result := ALeft.Score - ARight.Score;
        if Result = 0 then
          Result := Length(ALeft.Name) - Length(ARight.Name);
        if Result = 0 then
          Result := CompareText(ALeft.Name, ARight.Name);
      end));
    for var Item in Offers do
    begin
      if Length(Result) = MaxUnits then
        Break;
      if not MatchText(Item.Name, Result) then
        Result := Result + [Item.Name];
    end;
  finally
    Families.Free;
    Used.Free;
    Offers.Free;
  end;
end;

function TImports.Edits(const AFile, AUnit: string; AInInterface: Boolean): TArray<TImportEdit>;
var
  Tokens: TList<TToken>;
  Break_: string;

  // The first token behind the section word, or behind the heading of a program.
  function SectionStart(AKeyword: TKeyword): Integer;
  begin
    for var I := 0 to Tokens.Count - 1 do
      if Tokens[I].Keyword = AKeyword then
        Exit(I + 1);
    Result := -1;
  end;

  function Edit(const AFrom, ATo: TToken; ABehindFrom, ABehindTo: Boolean; const AText: string): TImportEdit;
  begin
    Result.Line := AFrom.Line;
    Result.Col := AFrom.Col;
    if ABehindFrom then
    begin
      Result.Line := AFrom.EndLine;
      Result.Col := AFrom.Col + Length(AFrom.Text);
    end;
    Result.EndLine := ATo.Line;
    Result.EndCol := ATo.Col;
    if ABehindTo then
    begin
      Result.EndLine := ATo.EndLine;
      Result.EndCol := ATo.Col + Length(ATo.Text);
    end;
    Result.NewText := AText;
  end;

  // Takes the unit out of the clause that starts at the token "uses".
  procedure Remove(AUses: Integer);
  var
    I, First, Last: Integer;
    Name: string;
  begin
    I := AUses + 1;
    while I < Tokens.Count do
    begin
      First := I;
      Name := Tokens[I].Text;
      while (I + 2 < Tokens.Count) and Tokens[I + 1].IsSymbol('.') do
      begin
        Inc(I, 2);
        Name := Name + '.' + Tokens[I].Text;
      end;
      Last := I;
      Inc(I);
      if SameText(Name, AUnit) then
      begin
        if Tokens[First - 1].IsSymbol(',') then
          Result := Result + [Edit(Tokens[First - 1], Tokens[Last], False, True, '')]
        else if (I < Tokens.Count) and Tokens[I].IsSymbol(',') and (I + 1 < Tokens.Count) then
          Result := Result + [Edit(Tokens[First], Tokens[I + 1], False, False, '')]
        else if I < Tokens.Count then
          // The only unit: the clause goes as a whole.
          Result := Result + [Edit(Tokens[AUses], Tokens[I], False, True, '')];
        Exit;
      end;
      if (I >= Tokens.Count) or not Tokens[I].IsSymbol(',') then
        Exit;
      Inc(I);
    end;
  end;

var
  Start, I: Integer;
begin
  Result := nil;
  var Text := FWorkspace.TextOf(AFile);
  Break_ := #10;
  if Text.Contains(#13#10) then
    Break_ := #13#10;
  Tokens := CodeTokens(Text, False);
  try
    var Unit_ := SectionStart(kwInterface) >= 0;
    if not Unit_ then
    begin
      // "program X;": the clause follows the heading.
      Start := -1;
      for I := 0 to Tokens.Count - 1 do
        if Tokens[I].IsSymbol(';') then
        begin
          Start := I + 1;
          Break;
        end;
    end
    else if AInInterface then
      Start := SectionStart(kwInterface)
    else
      Start := SectionStart(kwImplementation);
    if (Start < 1) or (Start >= Tokens.Count) then
      Exit;
    if Tokens[Start].Keyword = kwUses then
    begin
      for I := Start + 1 to Tokens.Count - 1 do
        if Tokens[I].IsSymbol(';') then
        begin
          var Added := ', ' + AUnit;
          if Tokens[I].Col + Length(Added) > MaxLine then
            Added := ',' + Break_ + '  ' + AUnit;
          Result := [Edit(Tokens[I], Tokens[I], False, False, Added)];
          Break;
        end;
    end
    else
      Result := [Edit(Tokens[Start - 1], Tokens[Start - 1], True, True,
        Break_ + Break_ + 'uses' + Break_ + '  ' + AUnit + ';')];
    // A unit cannot be named in both clauses.
    var Behind := SectionStart(kwImplementation);
    if Unit_ and AInInterface and (Behind >= 0) and (Behind < Tokens.Count) and (Tokens[Behind].Keyword = kwUses) then
      Remove(Behind);
  finally
    Tokens.Free;
  end;
end;

end.
