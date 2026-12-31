{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Code that is written from what is declared or used: missing implementations and accessors, members, variables,
// extracted methods, forward declarations; and the removal of methods that do nothing. All results are lists of
// text changes.
unit BadgerMemory.Generate;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections, System.Generics.Defaults, BadgerMemory.Workspace,
  BadgerMemory.Features, BadgerMemory.Refactor;

// Implementations of declared methods, fields and accessors of properties, methods of implemented interfaces. With
// a type name only for that type. AAdded names what is written.
function CompleteCode(AWorkspace: TWorkspace; const AFile, AType: string; out AAdded: TArray<string>): TArray<TChange>;
// A new member of a type: the declaration, and the implementation with ABody if it is a method.
function AddMember(AWorkspace: TWorkspace; const AFile, AType, ADeclaration, ABody, ASection: string): TArray<TChange>;
// Puts ACode in place of the implementation of a routine, heading included.
function ReplaceRoutine(AWorkspace: TWorkspace; const AFile, AName, ACode: string): TArray<TChange>;
// A local variable for the undeclared name at or behind a line; the type is taken from the code if AType is empty.
function DeclareVariable(AWorkspace: TWorkspace; const AFile, AName, AType: string; ALine: Integer): TArray<TChange>;
// The statements of the lines become a method of their own.
function ExtractMethod(AWorkspace: TWorkspace; const AFile: string; AFirst, ALast: Integer;
  const AName: string): TArray<TChange>;
// Methods without statements and comments that nothing refers to.
function RemoveEmptyMethods(AWorkspace: TWorkspace; AFeatures: TFeatures; const AFile: string;
  out ARemoved: TArray<string>): TArray<TChange>;
// "TFoo = class;" for classes that are named above their declaration in the same type section.
function AddForwards(AWorkspace: TWorkspace; const AFile: string; out AAdded: TArray<string>): TArray<TChange>;

implementation

uses
  System.StrUtils, System.Math, BadgerMemory.Lexer, BadgerMemory.Ast, BadgerMemory.Model, BadgerMemory.Resolver,
  BadgerMemory.TreeRules;

type
  // Text to insert, collected per line so that several additions keep their order.
  TInsertions = class
  private
    FLines: TList<Integer>;
    FText: TDictionary<Integer, string>;
  public
    constructor Create;
    destructor Destroy; override;
    // Before the given line.
    procedure Add(ALine: Integer; const AText: string);
    function Changes(const AFile: string): TArray<TChange>;
  end;

  // A file with its parsed form.
  TSource = class
    FileName, Break_: string;
    Code: TCode;
    Lines: TStringList;
    Model: TUnitModel;
    constructor Create(AWorkspace: TWorkspace; const AFile: string);
    destructor Destroy; override;
    function Indent(ALine: Integer): string;
    // The first line from ALine on that is not blank.
    function TypeNamed(const AName: string): TSymbol;
  end;

constructor TInsertions.Create;
begin
  inherited Create;
  FLines := TList<Integer>.Create;
  FText := TDictionary<Integer, string>.Create;
end;

destructor TInsertions.Destroy;
begin
  FText.Free;
  FLines.Free;
  inherited;
end;

procedure TInsertions.Add(ALine: Integer; const AText: string);
begin
  var Old := '';
  if not FText.TryGetValue(ALine, Old) then
    FLines.Add(ALine);
  FText.AddOrSetValue(ALine, Old + AText);
end;

function TInsertions.Changes(const AFile: string): TArray<TChange>;
begin
  SetLength(Result, FLines.Count);
  for var I := 0 to FLines.Count - 1 do
  begin
    Result[I].FileName := AFile;
    Result[I].Line := FLines[I];
    Result[I].Col := 1;
    Result[I].EndLine := FLines[I];
    Result[I].EndCol := 1;
    Result[I].NewText := FText[FLines[I]];
  end;
end;

constructor TSource.Create(AWorkspace: TWorkspace; const AFile: string);
begin
  inherited Create;
  FileName := AFile;
  Model := AWorkspace.ModelWithTree(AFile);
  if Model = nil then
    raise EArgumentException.Create('the file cannot be read');
  if Model.Parsed.Source.Diagnostics.Count > 0 then
    raise EArgumentException.Create('the file has syntax errors');
  var Text := AWorkspace.TextOf(AFile);
  Break_ := #10;
  if Text.Contains(#13#10) then
    Break_ := #13#10;
  Code := TCode.Create(Text);
  Lines := TStringList.Create;
  Lines.Text := Text;
end;

destructor TSource.Destroy;
begin
  Lines.Free;
  Code.Free;
  inherited;
end;

function TSource.Indent(ALine: Integer): string;
begin
  var Line := Lines[ALine - 1];
  Result := Copy(Line, 1, Length(Line) - Length(Line.TrimLeft));
end;

function TSource.TypeNamed(const AName: string): TSymbol;
begin
  for var Symbol in Model.Symbols do
    if (Symbol.Kind in [skClass, skRecord, skObject, skHelper]) and
      (SameText(Symbol.Name, AName) or SameText(Symbol.QualifiedName, AName) or
      EndsText('.' + AName, Symbol.QualifiedName) and (Symbol.Parent.Kind = skUnit)) then
      Exit(Symbol);
  raise EArgumentException.CreateFmt('the file declares no class or record %s', [AName]);
end;

// The type as it stands in front of a method name: "TOuter.TInner<T>".
function HeadingName(AType: TSymbol): string;
begin
  Result := AType.Name;
  if AType.GenericParams <> nil then
    Result := Result + '<' + string.Join(', ', AType.GenericParams) + '>';
  if (AType.Parent <> nil) and (AType.Parent.Kind <> skUnit) then
    Result := HeadingName(AType.Parent) + '.' + Result;
end;

// The heading of an implementation from a declaration: defaults and directives do not belong there.
function ImplementationHeading(ACode: TCode; AName: Integer; const AQualifier: string): string;
var
  Start, I, Open, Close: Integer;
begin
  Start := AName - 1;
  while (Start > 0) and not (ACode.Items[Start].Keyword in [kwProcedure, kwFunction, kwConstructor, kwDestructor]) and
    not ACode.Items[Start].Is_('operator') do
    Dec(Start);
  Result := ACode.Items[Start].Text + ' ';
  // "class procedure", not the "class" that opens a type.
  if (Start > 0) and (ACode.Items[Start - 1].Keyword = kwClass) and not ACode.Is_(Start - 2, '=') then
    Result := 'class ' + Result;
  if AQualifier <> '' then
    Result := Result + AQualifier + '.';
  Result := Result + ACode.Items[AName].Text;
  I := AName + 1;
  if ACode.Is_(I, '<') then
  begin
    while not ACode.Is_(I, '>') do
      Inc(I);
    Result := Result + ACode.Source(AName + 1, I);
    Inc(I);
  end;
  if ACode.Is_(I, '(') then
  begin
    Open := I;
    Close := ACode.Closing(Open);
    Result := Result + Written(Parameters(ACode, Open + 1, Close - 1), False);
    I := Close + 1;
  end;
  if ACode.Is_(I, ':') then
  begin
    Close := I;
    while (Close < ACode.Items.Count - 1) and not ACode.Is_(Close, ';') do
      Inc(Close);
    Result := Result + ACode.Source(I, Close - 1);
  end;
  Result := Result + ';';
end;

// The line in front of which new implementations of the type go.
function ImplementationPlace(ASource: TSource; AType: TSymbol): Integer;
begin
  Result := 0;
  if AType <> nil then
    for var Member in AType.Members do
      if Member.IsRoutine and (Member.ImplLine > 0) and (Member.ImplFileIndex = 0) then
        Result := Max(Result, Member.ImplEndLine + 1);
  if Result > 0 then
  begin
    while (Result <= ASource.Lines.Count) and (ASource.Lines[Result - 1].Trim = '') do
      Inc(Result);
    Exit;
  end;
  // In front of what runs at the start and the end, else in front of the final "end.".
  var Code := ASource.Code;
  for var I := 0 to Code.Items.Count - 1 do
    if Code.Items[I].Keyword in [kwInitialization, kwFinalization] then
      Exit(Code.Items[I].Line);
  for var I := Code.Items.Count - 1 downto 1 do
    if Code.Is_(I, '.') and (Code.Items[I - 1].Keyword = kwEnd) then
      Exit(Code.Items[I - 1].Line);
  raise EArgumentException.Create('there is no place for implementations');
end;

function Block(const AHeading, ABody, ABreak: string): string;
begin
  Result := AHeading + ABreak;
  var Body := ABody.TrimRight;
  // A body with its own "var" or "begin" is taken as it is.
  if StartsText('var', Body.TrimLeft) or StartsText('begin', Body.TrimLeft) then
    Result := Result + Body + ABreak
  else if Body = '' then
    Result := Result + 'begin' + ABreak + ABreak + 'end;' + ABreak
  else
    Result := Result + 'begin' + ABreak + Body + ABreak + 'end;' + ABreak;
  Result := Result + ABreak;
end;

// The line of the class in front of which a member of the section goes; ANeedsWord if the section is missing.
function SectionPlace(ASource: TSource; AType: TSymbol; const ASection: string; AField: Boolean;
  out ANeedsWord: Boolean): Integer;
var
  Code: TCode;

  function IsSection(AIndex: Integer): Boolean;
  begin
    Result := MatchText(Code.Items[AIndex].Text, ['private', 'protected', 'public', 'published', 'strict']);
  end;

begin
  Code := ASource.Code;
  ANeedsWord := False;
  var Last := AType.EndLine;
  var Found := False;
  for var I := 0 to Code.Items.Count - 1 do
  begin
    var Line := Code.Items[I].Line;
    if (Line <= AType.StartLine) or (Line >= Last) then
      Continue;
    if Found and IsSection(I) then
      Exit(Line);
    if not Found and SameText(Code.Items[I].Text, ASection) then
    begin
      Found := True;
      // Fields stand in front of the methods of their section.
      if AField then
        Exit(Line + 1);
    end;
  end;
  if not Found then
  begin
    ANeedsWord := True;
    // "private" goes in front of the public part, everything else at the end.
    if SameText(ASection, 'private') then
      for var I := 0 to Code.Items.Count - 1 do
        if (Code.Items[I].Line > AType.StartLine) and (Code.Items[I].Line < Last) and
          MatchText(Code.Items[I].Text, ['protected', 'public', 'published']) then
          Exit(Code.Items[I].Line);
  end;
  Result := Last;
end;

procedure Declare(ASource: TSource; AInsertions: TInsertions; AType: TSymbol; const ASection: string; AField: Boolean;
  const ALines: TArray<string>; var AOpened: TArray<string>);
var
  NeedsWord: Boolean;
begin
  if ALines = nil then
    Exit;
  var Line := SectionPlace(ASource, AType, ASection, AField, NeedsWord);
  var Margin := ASource.Indent(AType.EndLine);
  var Text := '';
  // A section that several additions open is opened once.
  if NeedsWord and not MatchText(AType.Name + ':' + ASection, AOpened) then
  begin
    Text := Margin + ASection + ASource.Break_;
    AOpened := AOpened + [AType.Name + ':' + ASection];
  end;
  for var Item in ALines do
    Text := Text + Margin + '  ' + Item + ASource.Break_;
  AInsertions.Add(Line, Text);
end;

function CompleteCode(AWorkspace: TWorkspace; const AFile, AType: string; out AAdded: TArray<string>): TArray<TChange>;
var
  Source: TSource;
  Insertions: TInsertions;
  Resolver: TResolver;
  Opened: TArray<string>;

  // Fields and accessors that a property names and the type does not have.
  procedure Properties(AClass: TSymbol; var AImplementations: string);
  var
    Fields, Methods: TArray<string>;
    Seen: TDictionary<string, Boolean>;

    function Missing(const AName: string): Boolean;
    begin
      Result := (AClass.FindMember(AName) = nil) and not Seen.ContainsKey(LowerCase(AName));
      for var Base in Resolver.Ancestors(AClass) do
        Result := Result and (Base.FindMember(AName) = nil);
      if Result then
        Seen.Add(LowerCase(AName), True);
    end;

  begin
    Fields := nil;
    Methods := nil;
    Seen := TDictionary<string, Boolean>.Create;
    try
      var Code := Source.Code;
      for var Member in AClass.Members do
      begin
        if Member.Kind <> skProperty then
          Continue;
        var Name := Code.At(Member.Line, Member.Col);
        if (Name < 0) or not Code.Is_(Name + 1, ':') then
          Continue;
        var Stop := Name + 2;
        while (Stop < Code.Items.Count) and not Code.Is_(Stop, ';') and
          not MatchText(Code.Items[Stop].Text, ['read', 'write', 'default', 'stored', 'implements', 'nodefault']) do
          Inc(Stop);
        var Kind := Code.Source(Name + 2, Stop - 1);
        var IsClass := (Name > 1) and (Code.Items[Name - 2].Keyword = kwClass);
        var Prefix := IfThen(IsClass, 'class ');
        while (Stop + 1 < Code.Items.Count) and not Code.Is_(Stop, ';') do
        begin
          var Word := LowerCase(Code.Items[Stop].Text);
          var Accessor := Code.Items[Stop + 1].Text;
          Inc(Stop);
          if ((Word <> 'read') and (Word <> 'write')) or (Code.Items[Stop].Kind <> tkIdentifier) or
            Code.Is_(Stop + 1, '.') or not Missing(Accessor) then
            Continue;
          if StartsText('F', Accessor) then
          begin
            Fields := Fields + [IfThen(IsClass, 'class var ') + Accessor + ': ' + Kind + ';'];
            AAdded := AAdded + [AClass.Name + '.' + Accessor];
            Continue;
          end;
          // The field an accessor method works on.
          var Field := 'F' + Member.Name;
          if Missing(Field) then
          begin
            Fields := Fields + [IfThen(IsClass, 'class var ') + Field + ': ' + Kind + ';'];
            AAdded := AAdded + [AClass.Name + '.' + Field];
          end;
          var Static_ := IfThen(IsClass, ' static;');
          if Word = 'write' then
          begin
            Methods := Methods + [Prefix + 'procedure ' + Accessor + '(const Value: ' + Kind + ');' + Static_];
            AImplementations := AImplementations + Block(Prefix + 'procedure ' + HeadingName(AClass) + '.' + Accessor +
              '(const Value: ' + Kind + ');', '  ' + Field + ' := Value;', Source.Break_);
          end
          else
          begin
            Methods := Methods + [Prefix + 'function ' + Accessor + ': ' + Kind + ';' + Static_];
            AImplementations := AImplementations + Block(Prefix + 'function ' + HeadingName(AClass) + '.' + Accessor +
              ': ' + Kind + ';', '  Result := ' + Field + ';', Source.Break_);
          end;
          AAdded := AAdded + [AClass.Name + '.' + Accessor];
        end;
      end;
      Declare(Source, Insertions, AClass, 'private', True, Fields, Opened);
      Declare(Source, Insertions, AClass, 'private', False, Methods, Opened);
    finally
      Seen.Free;
    end;
  end;

  // "IShape.Area = ComputeArea" provides a method under another name; "implements" hands a whole interface to a
  // property. Both are collected, names in lower case.
  procedure Provided(ANode: TNode; ASeen, ADelegated: TDictionary<string, Boolean>);
  begin
    if ANode = nil then
      Exit;
    if ANode.Kind = nkResolution then
      ASeen.AddOrSetValue(LowerCase(ANode.Name.Substring(ANode.Name.LastIndexOf('.') + 1)), True);
    for var I := 0 to ANode.Count - 1 do
      if (ANode.Kind = nkSpecifier) and (ANode.Name = 'implements') then
      begin
        var Name := ANode[I].Name;
        ADelegated.AddOrSetValue(LowerCase(Name.Substring(Name.LastIndexOf('.') + 1)), True);
      end
      else
        Provided(ANode[I], ASeen, ADelegated);
  end;

  // Methods of implemented interfaces that neither the class nor an ancestor has.
  procedure Interfaces(AClass: TSymbol; var AImplementations: string);
  var
    Declarations: TArray<string>;
    Seen, Delegated: TDictionary<string, Boolean>;
  begin
    if (AClass.Kind <> skClass) or (AClass.Ancestors = nil) then
      Exit;
    Declarations := nil;
    Seen := TDictionary<string, Boolean>.Create;
    Delegated := TDictionary<string, Boolean>.Create;
    try
      Provided(AClass.Node, Seen, Delegated);
      for var Ref in AClass.Ancestors do
      begin
        var Contract := Resolver.TypeNamed(Source.Model, Ref.Name);
        if (Contract = nil) or (Contract.Kind <> skInterface) or Delegated.ContainsKey(LowerCase(Contract.Name)) then
          Continue;
        for var Part in [Contract] + Resolver.Ancestors(Contract) do
        begin
          if MatchText(Part.Name, ['IInterface', 'IUnknown']) then
            Continue;
          var Code := TCode.Create(AWorkspace.TextOf(Part.Owner.FileName));
          try
            for var Method in Part.Members do
            begin
              if not Method.IsRoutine or Seen.ContainsKey(LowerCase(Method.Name)) or
                (AClass.FindMember(Method.Name) <> nil) then
                Continue;
              var Inherited_ := False;
              for var Base in Resolver.Ancestors(AClass) do
                Inherited_ := Inherited_ or (Base.Kind = skClass) and (Base.FindMember(Method.Name) <> nil);
              var Name := Code.At(Method.Line, Method.Col);
              if Inherited_ or (Name < 0) then
                Continue;
              Seen.Add(LowerCase(Method.Name), True);
              Declarations := Declarations + [ImplementationHeading(Code, Name, '')];
              AImplementations := AImplementations + Block(ImplementationHeading(Code, Name, HeadingName(AClass)), '',
                Source.Break_);
              AAdded := AAdded + [AClass.Name + '.' + Method.Name];
            end;
          finally
            Code.Free;
          end;
        end;
      end;
      Declare(Source, Insertions, AClass, 'public', False, Declarations, Opened);
    finally
      Delegated.Free;
      Seen.Free;
    end;
  end;

begin
  AAdded := nil;
  Opened := nil;
  Source := TSource.Create(AWorkspace, AFile);
  Insertions := TInsertions.Create;
  Resolver := TResolver.Create(AWorkspace);
  try
    for var Problem in CheckTree(Source.Model.Parsed.Root) do
      if Problem.Differs then
        raise EArgumentException.CreateFmt('line %d: %s; correct it first', [Problem.Line, Problem.Message]);
    var Wanted: TSymbol := nil;
    if AType <> '' then
      Wanted := Source.TypeNamed(AType);
    for var Symbol in Source.Model.Symbols do
    begin
      if not (Symbol.Kind in [skClass, skRecord, skObject, skHelper]) or (Symbol.FileIndex <> 0) or
        (Wanted <> nil) and (Symbol <> Wanted) or (Symbol.Members = nil) then
        Continue;
      var Text := '';
      for var Member in Symbol.Members do
      begin
        if not Member.IsRoutine or (Member.ImplLine > 0) or (Member.FileIndex <> 0) or (sfAbstract in Member.Flags) or
          (sfExternal in Member.Flags) then
          Continue;
        var Name := Source.Code.At(Member.Line, Member.Col);
        if Name < 0 then
          Continue;
        Text := Text + Block(ImplementationHeading(Source.Code, Name, HeadingName(Symbol)), '', Source.Break_);
        AAdded := AAdded + [Symbol.Name + '.' + Member.Name];
      end;
      Properties(Symbol, Text);
      Interfaces(Symbol, Text);
      if Text <> '' then
        Insertions.Add(ImplementationPlace(Source, Symbol), Text);
    end;
    Result := Insertions.Changes(AFile);
  finally
    Resolver.Free;
    Insertions.Free;
    Source.Free;
  end;
end;

function AddMember(AWorkspace: TWorkspace; const AFile, AType, ADeclaration, ABody, ASection: string): TArray<TChange>;
var
  Opened: TArray<string>;
begin
  Opened := nil;
  var Source := TSource.Create(AWorkspace, AFile);
  var Insertions := TInsertions.Create;
  try
    var Symbol := Source.TypeNamed(AType);
    var Text := ADeclaration.Trim;
    if not Text.EndsWith(';') then
      Text := Text + ';';
    var Given := TCode.Create(Text);
    try
      var Index := 0;
      if (Given.Items.Count > 1) and (Given.Items[0].Keyword = kwClass) then
        Index := 1;
      var Routine := Given.Items[Index].Keyword in [kwProcedure, kwFunction, kwConstructor, kwDestructor];
      var Field := not Routine and not Given.Items[Index].Is_('property');
      var Section := ASection;
      if Section = '' then
        Section := IfThen(Field, 'private', 'public');
      if not MatchText(Section, ['private', 'protected', 'public', 'published']) then
        raise EArgumentException.Create('the section is private, protected, public or published');
      if Routine then
      begin
        if Symbol.FindMember(Given.Items[Index + 1].Text) <> nil then
          if not ContainsText(Text, 'overload') then
            raise EArgumentException.CreateFmt('%s already has %s', [Symbol.Name, Given.Items[Index + 1].Text]);
      end;
      Declare(Source, Insertions, Symbol, LowerCase(Section), Field, [Text], Opened);
      if Routine and not ContainsText(Text, ' abstract') and not ContainsText(Text, ';abstract') then
        Insertions.Add(ImplementationPlace(Source, Symbol),
          Block(ImplementationHeading(Given, Index + 1, HeadingName(Symbol)), ABody, Source.Break_));
    finally
      Given.Free;
    end;
    Result := Insertions.Changes(AFile);
  finally
    Insertions.Free;
    Source.Free;
  end;
end;

function ReplaceRoutine(AWorkspace: TWorkspace; const AFile, AName, ACode: string): TArray<TChange>;
var
  Found: TArray<TSymbol>;
  Change_: TChange;
begin
  var Source := TSource.Create(AWorkspace, AFile);
  try
    Found := nil;
    for var Symbol in Source.Model.Symbols do
      if Symbol.IsRoutine and (Symbol.ImplLine > 0) and (Symbol.ImplFileIndex = 0) and
        (SameText(Symbol.Name, AName) or EndsText('.' + AName, Symbol.QualifiedName) or
        SameText(Symbol.QualifiedName, AName)) then
        Found := Found + [Symbol];
    if Length(Found) <> 1 then
      raise EArgumentException.CreateFmt('%d implementations are named %s', [Length(Found), AName]);
    var Text := ACode.Replace(#13#10, #10).TrimRight.Replace(#10, Source.Break_);
    if not ContainsText(Text, 'begin') and not ContainsText(Text, 'asm') then
      raise EArgumentException.Create('the new code has no body');
    Change_.FileName := AFile;
    Change_.Line := Found[0].ImplLine;
    Change_.Col := 1;
    Change_.EndLine := Found[0].ImplEndLine;
    Change_.EndCol := Length(Source.Lines[Found[0].ImplEndLine - 1]) + 1;
    Change_.NewText := Text;
    Result := [Change_];
  finally
    Source.Free;
  end;
end;

// The innermost routine with a body around a line.
function RoutineAt(ANode: TNode; ALine: Integer): TNode;
begin
  Result := nil;
  for var I := 0 to ANode.Count - 1 do
  begin
    var Child := RoutineAt(ANode[I], ALine);
    if Child <> nil then
      Exit(Child);
  end;
  if (ANode.Kind = nkRoutine) and (ANode.FileIndex = 0) and (ANode.StartLine <= ALine) and (ANode.EndLine >= ALine) and
    ANode.Has(nkBlock) then
    Result := ANode;
end;

// Adds "Name: Type;" lines to the variables of a routine.
procedure AddVariables(ASource: TSource; AInsertions: TInsertions; ARoutine: TNode; const ALines: TArray<string>);
begin
  var Body := ARoutine.Find(nkBlock);
  var Margin := ASource.Indent(Body.StartLine);
  var Text := '';
  if not ARoutine.Has(nkVarSection) then
    Text := Margin + 'var' + ASource.Break_;
  for var Item in ALines do
    Text := Text + Margin + '  ' + Item + ASource.Break_;
  AInsertions.Add(Body.StartLine, Text);
end;

function DeclareVariable(AWorkspace: TWorkspace; const AFile, AName, AType: string; ALine: Integer): TArray<TChange>;

  // The first statement from the line on that gives the variable a value.
  function Source_(ANode: TNode; out ALoop: Boolean): TNode;
  begin
    Result := nil;
    if (ANode.Kind in [nkAssign, nkFor, nkForIn]) and (ANode.StartLine >= ALine) and (ANode.Count > 1) and
      SameText(ANode[0].Name, AName) then
    begin
      ALoop := ANode.Kind = nkForIn;
      Exit(ANode[1]);
    end;
    for var I := 0 to ANode.Count - 1 do
    begin
      Result := Source_(ANode[I], ALoop);
      if Result <> nil then
        Exit;
    end;
  end;

begin
  var Source := TSource.Create(AWorkspace, AFile);
  var Insertions := TInsertions.Create;
  var Resolver := TResolver.Create(AWorkspace);
  try
    var Routine := RoutineAt(Source.Model.Parsed.Root, ALine);
    if Routine = nil then
      raise EArgumentException.Create('the line is in no routine');
    var Kind := AType;
    if Kind = '' then
    begin
      var Loop := False;
      var Value := Source_(Routine, Loop);
      if Value <> nil then
        if Value.Kind = nkNumber then
          Kind := IfThen(Value.Name.StartsWith('$') or (Value.Name.IndexOfAny(['.', 'e', 'E']) < 0), 'Integer', 'Double')
        else if Value.Kind = nkString then
          Kind := 'string'
        else if (Value.Kind = nkIdentifier) and MatchText(Value.Name, ['True', 'False']) then
          Kind := 'Boolean'
        else
        begin
          var Context := Resolver.ContextAt(Source.Model, Value.StartLine, Value.StartCol);
          var Found := Resolver.TypeOfExpression(Context, Value);
          if Loop and (Found <> nil) then
            Found := Found.Element;
          if Found <> nil then
            Kind := Found.Text;
        end;
    end;
    if Kind = '' then
      raise EArgumentException.CreateFmt('the type of %s cannot be told; give it', [AName]);
    AddVariables(Source, Insertions, Routine, [AName + ': ' + Kind + ';']);
    Result := Insertions.Changes(AFile);
  finally
    Resolver.Free;
    Insertions.Free;
    Source.Free;
  end;
end;

type
  TUse = record
    Symbol: TSymbol;
    Inside, Outside, Changed: Boolean;
  end;

function ExtractMethod(AWorkspace: TWorkspace; const AFile: string; AFirst, ALast: Integer;
  const AName: string): TArray<TChange>;
var
  Source: TSource;
  Uses_: TList<TUse>;
  Statements: TArray<TNode>;
  InLoop: Boolean;

  // The statements of one list that fill the lines.
  procedure Find(ANode: TNode; ALoop: Boolean);
  begin
    if Statements <> nil then
      Exit;
    if ANode.Kind in [nkBlock, nkRepeat, nkElse, nkExcept, nkFinally] then
    begin
      var Picked: TArray<TNode> := nil;
      for var I := 0 to ANode.Count - 1 do
        if (ANode[I].StartLine >= AFirst) and (ANode[I].EndLine <= ALast) then
          Picked := Picked + [ANode[I]]
        else if (ANode[I].StartLine <= ALast) and (ANode[I].EndLine >= AFirst) then
        begin
          Picked := nil;
          Break;
        end;
      if Picked <> nil then
      begin
        Statements := Picked;
        InLoop := ALoop;
        Exit;
      end;
    end;
    for var I := 0 to ANode.Count - 1 do
      Find(ANode[I], ALoop or (ANode.Kind in [nkFor, nkForIn, nkWhile, nkRepeat]));
  end;

  function TypeText(ASymbol: TSymbol): string;
  begin
    var Name := Source.Code.At(ASymbol.Line, ASymbol.Col);
    var I := Name;
    while (I >= 0) and (I < Source.Code.Items.Count) and not Source.Code.Is_(I, ':') do
    begin
      if Source.Code.Is_(I, ';') or Source.Code.Is_(I, ':=') or Source.Code.Is_(I, ')') then
        I := Source.Code.Items.Count
      else
        Inc(I);
    end;
    if (Name < 0) or (I >= Source.Code.Items.Count) then
      raise EArgumentException.CreateFmt('the type of %s is not written; declare it', [ASymbol.Name]);
    var Stop := I + 1;
    var Depth := 0;
    while (Stop < Source.Code.Items.Count) and ((Depth > 0) or not (Source.Code.Is_(Stop, ';') or
      Source.Code.Is_(Stop, ')') or Source.Code.Is_(Stop, '=') or Source.Code.Is_(Stop, ':='))) do
    begin
      if Source.Code.Is_(Stop, '<') or Source.Code.Is_(Stop, '[') or Source.Code.Is_(Stop, '(') then
        Inc(Depth)
      else if Source.Code.Is_(Stop, '>') or Source.Code.Is_(Stop, ']') or Source.Code.Is_(Stop, ')') then
        Dec(Depth);
      Inc(Stop);
    end;
    Result := Source.Code.Source(I + 1, Stop - 1);
  end;

begin
  if not IsValidIdent(AName) then
    raise EArgumentException.CreateFmt('"%s" is not a valid name', [AName]);
  Source := TSource.Create(AWorkspace, AFile);
  Uses_ := TList<TUse>.Create;
  var Insertions := TInsertions.Create;
  var Resolver := TResolver.Create(AWorkspace);
  try
    var Routine := RoutineAt(Source.Model.Parsed.Root, AFirst);
    if Routine = nil then
      raise EArgumentException.Create('the lines are in no routine');
    Statements := nil;
    Find(Routine.Find(nkBlock), False);
    if Statements = nil then
      raise EArgumentException.Create('the lines are not complete statements of one block');
    var First := Statements[0].StartLine;
    var Last := Statements[High(Statements)].EndLine;
    var Code := Source.Code;
    for var Token in Code.Items do
      if (Token.Line >= First) and (Token.Line <= Last) and
        MatchText(Token.Text, ['Exit', 'Break', 'Continue', 'Result', 'with', 'inherited']) then
        raise EArgumentException.CreateFmt('"%s" in line %d does not work in a method of its own',
          [Token.Text, Token.Line]);

    // The locals and parameters of the routine, and where they are used.
    Resolver.Walk(Source.Model,
      procedure(const AItem: TOccurrence)
      begin
        if not (AItem.Symbol.Kind in [skLocal, skParam]) or (AItem.FileIndex <> 0) or
          (AItem.Line < Routine.StartLine) or (AItem.Line > Routine.EndLine) or SameText(AItem.Symbol.Name, 'Self') then
          Exit;
        var Index := -1;
        for var I := 0 to Uses_.Count - 1 do
          if Uses_[I].Symbol = AItem.Symbol then
            Index := I;
        var Item := Default(TUse);
        if Index >= 0 then
          Item := Uses_[Index]
        else
          Item.Symbol := AItem.Symbol;
        if (AItem.Line >= First) and (AItem.Line <= Last) then
        begin
          Item.Inside := True;
          // Anything but plain reading may change it: assignment, argument, member.
          var At := Code.At(AItem.Line, AItem.Col);
          Item.Changed := Item.Changed or AItem.IsWrite or (At < 0) or Code.Is_(At - 1, '(') or
            Code.Is_(At - 1, ',') or Code.Is_(At - 1, '@') or Code.Is_(At + 1, '.') or Code.Is_(At + 1, '[') or
            (At > 0) and (Code.Items[At - 1].Keyword = kwFor);
        end
        else if not AItem.IsDeclaration then
          Item.Outside := True;
        if Index >= 0 then
          Uses_[Index] := Item
        else
          Uses_.Add(Item);
      end);

    var Heading: TArray<string> := nil;
    var Passed: TArray<string> := nil;
    var Locals: TArray<string> := nil;
    var Moved: TArray<Integer> := nil;
    for var Item in Uses_ do
    begin
      if not Item.Inside then
        Continue;
      var Kind := TypeText(Item.Symbol);
      var Own := (Item.Symbol.Kind = skLocal) and not Item.Outside and
        ((Item.Symbol.Line >= First) and (Item.Symbol.Line <= Last) or not InLoop);
      if (Item.Symbol.Line >= First) and (Item.Symbol.Line <= Last) then
      begin
        if Item.Outside then
          raise EArgumentException.CreateFmt('%s is declared in the lines and used behind them', [Item.Symbol.Name]);
        Continue;
      end;
      if Own then
      begin
        Locals := Locals + [Item.Symbol.Name + ': ' + Kind + ';'];
        // A declaration that stands alone on its line goes away.
        var Declared := Source.Lines[Item.Symbol.Line - 1].Trim;
        if (Item.Symbol.Kind = skLocal) and StartsText(Item.Symbol.Name + ':', Declared) and
          (Declared.IndexOf(';') = Declared.Length - 1) then
          Moved := Moved + [Item.Symbol.Line];
      end
      else
      begin
        // What the routine takes as constant cannot be passed on as variable.
        var Constant := False;
        if Item.Symbol.Kind = skParam then
        begin
          var At := Code.At(Item.Symbol.Line, Item.Symbol.Col) - 1;
          while (At > 0) and not (Code.Is_(At, '(') or Code.Is_(At, ';')) do
            Dec(At);
          Constant := Code.Items[At + 1].Keyword = kwConst;
        end;
        Heading := Heading + [IfThen(Item.Changed and not Constant, 'var ', 'const ') + Item.Symbol.Name + ': ' + Kind];
        Passed := Passed + [Item.Symbol.Name];
      end;
    end;

    // The class of the routine, from its qualified heading.
    var Owner: TSymbol := nil;
    var Qualifier := '';
    for var Symbol in Source.Model.Symbols do
      if Symbol.IsRoutine and (Symbol.ImplLine = Routine.Line) and (Symbol.Parent <> nil) and
        (Symbol.Parent.Kind <> skUnit) then
        Owner := Symbol.Parent;
    if Owner <> nil then
      Qualifier := HeadingName(Owner) + '.';
    var Signature := AName;
    if Heading <> nil then
      Signature := Signature + '(' + string.Join('; ', Heading) + ')';

    var Body := '';
    var Margin := Source.Indent(First);
    for var Line := First to Last do
      if Source.Lines[Line - 1].StartsWith(Margin) then
        Body := Body + '  ' + Source.Lines[Line - 1].Substring(Length(Margin)) + Source.Break_
      else
        Body := Body + Source.Lines[Line - 1] + Source.Break_;
    var Method := 'procedure ' + Qualifier + Signature + ';' + Source.Break_;
    if Locals <> nil then
      Method := Method + 'var' + Source.Break_ + '  ' + string.Join(Source.Break_ + '  ', Locals) + Source.Break_;
    Method := Method + 'begin' + Source.Break_ + Body + 'end;' + Source.Break_ + Source.Break_;
    var Call := Margin + AName;
    if Passed <> nil then
      Call := Call + '(' + string.Join(', ', Passed) + ')';

    var Replaced: TChange;
    Replaced.FileName := AFile;
    Replaced.Line := First;
    Replaced.Col := 1;
    Replaced.EndLine := Last;
    Replaced.EndCol := Length(Source.Lines[Last - 1]) + 1;
    Replaced.NewText := Call + ';';
    if Owner <> nil then
    begin
      var Opened: TArray<string> := nil;
      if Owner.FindMember(AName) <> nil then
        raise EArgumentException.CreateFmt('%s already has %s', [Owner.Name, AName]);
      var Prefix := '';
      if StartsText('class ', Source.Lines[Routine.Line - 1].TrimLeft) then
        Prefix := 'class ';
      if Prefix <> '' then
        Method := Prefix + Method;
      Declare(Source, Insertions, Owner, 'private', False, [Prefix + 'procedure ' + Signature + ';'], Opened);
    end;
    Insertions.Add(Routine.StartLine, Method);
    Result := Insertions.Changes(AFile) + [Replaced];
    for var Line in Moved do
    begin
      var Gone := Replaced;
      Gone.Line := Line;
      Gone.EndLine := Line + 1;
      Gone.EndCol := 1;
      Gone.NewText := '';
      Result := Result + [Gone];
    end;
  finally
    Resolver.Free;
    Insertions.Free;
    Uses_.Free;
    Source.Free;
  end;
end;

function RemoveEmptyMethods(AWorkspace: TWorkspace; AFeatures: TFeatures; const AFile: string;
  out ARemoved: TArray<string>): TArray<TChange>;
var
  Source: TSource;
  List: TList<TChange>;

  procedure Cut(AFirst, ALast: Integer);
  var
    Item: TChange;
  begin
    Item.FileName := AFile;
    Item.Line := AFirst;
    Item.Col := 1;
    Item.EndLine := ALast + 1;
    Item.EndCol := 1;
    Item.NewText := '';
    List.Add(Item);
  end;

  function Empty(AMethod: TSymbol): Boolean;
  begin
    var Text := '';
    for var Line := AMethod.ImplLine to AMethod.ImplEndLine do
      Text := Text + ' ' + Source.Lines[Line - 1];
    // A comment says why it is empty.
    if Text.Contains('//') or Text.Contains('{') or Text.Contains('(*') then
      Exit(False);
    var Code := TCode.Create(Text);
    try
      var Count := Code.Items.Count;
      Result := (Count > 3) and (Code.Items[Count - 3].Keyword = kwBegin) and (Code.Items[Count - 2].Keyword = kwEnd);
    finally
      Code.Free;
    end;
  end;

begin
  ARemoved := nil;
  Source := TSource.Create(AWorkspace, AFile);
  List := TList<TChange>.Create;
  try
    for var Symbol in Source.Model.Symbols do
    begin
      if (Symbol.Kind <> skMethod) or (Symbol.ImplLine = 0) or (Symbol.FileIndex <> 0) or (Symbol.Parent = nil) or
        (Symbol.Parent.Kind <> skClass) or (Symbol.Visibility in [visPublished]) or
        (Symbol.Flags * [sfVirtual, sfOverride, sfAbstract, sfOverload] <> []) or (Symbol.StartLine <> Symbol.EndLine) or
        not Empty(Symbol) or (Symbol.Parent.Ancestors <> nil) and (Symbol.Parent.Ancestors.Count > 1) or
        ContainsText(Source.Lines[Symbol.Line - 1], 'message') then
        Continue;
      var Found := AFeatures.Lookup(Symbol.QualifiedName);
      if (Length(Found) <> 1) or (AFeatures.FormsNaming(Symbol.Name, False) <> nil) then
        Continue;
      var Used := False;
      try
        for var Place in AFeatures.Rename(AFile, Symbol.Line, Symbol.Col, Symbol.Name + '_Probe') do
          Used := Used or (Place.Line <> Symbol.Line) and (Place.Line <> Symbol.ImplLine) or
            not SameText(Place.FileName, AFile);
      except
        on EArgumentException do
          Used := True;
      end;
      if Used then
        Continue;
      Cut(Symbol.Line, Symbol.Line);
      var Last := Symbol.ImplEndLine;
      if (Last < Source.Lines.Count) and (Source.Lines[Last].Trim = '') then
        Inc(Last);
      Cut(Symbol.ImplLine, Last);
      ARemoved := ARemoved + [Symbol.QualifiedName];
    end;
    Result := List.ToArray;
  finally
    List.Free;
    Source.Free;
  end;
end;

function AddForwards(AWorkspace: TWorkspace; const AFile: string; out AAdded: TArray<string>): TArray<TChange>;
begin
  AAdded := nil;
  var Source := TSource.Create(AWorkspace, AFile);
  var Insertions := TInsertions.Create;
  try
    var Code := Source.Code;
    var Section := -1;
    for var I := 0 to Code.Items.Count - 2 do
    begin
      var Token := Code.Items[I];
      // A new declaration part ends the type section.
      if Token.Keyword = kwType then
        Section := I
      else if (Token.Keyword in [kwVar, kwConst, kwImplementation, kwBegin]) and (I > 0) and Code.Is_(I - 1, ';') then
        Section := -1;
      if (Section < 0) or (Token.Kind <> tkIdentifier) then
        Continue;
      for var Symbol in Source.Model.Symbols do
      begin
        if not (Symbol.Kind in [skClass, skInterface]) or not SameText(Symbol.Name, Token.Text) or
          (Symbol.FileIndex <> 0) or (Symbol.StartLine <= Token.Line) or MatchText(Symbol.Name, AAdded) or
          Code.Is_(I + 1, '=') then
          Continue;
        // "Name = class;" above the use is the forward declaration that is asked for.
        var Declared := False;
        for var J := I - 1 downto Section + 1 do
          Declared := Declared or SameText(Code.Items[J].Text, Symbol.Name) and Code.Is_(J + 1, '=') and
            Code.Is_(J + 3, ';') and MatchText(Code.Items[J + 2].Text, ['class', 'interface', 'dispinterface']);
        if Declared then
          Continue;
        // Declared in the same section: no other section word lies between.
        var Same := True;
        for var J := I to Code.Items.Count - 1 do
        begin
          if Code.Items[J].Line >= Symbol.StartLine then
            Break;
          if Code.Items[J].Keyword in [kwType, kwImplementation] then
            Same := False;
        end;
        if not Same then
          Continue;
        var Line := Code.Items[Section + 1].Line;
        var Word := 'class';
        if Symbol.Kind = skInterface then
          Word := 'interface';
        Insertions.Add(Line, Source.Indent(Line) + Symbol.Name + ' = ' + Word + ';' + Source.Break_);
        AAdded := AAdded + [Symbol.Name];
      end;
    end;
    Result := Insertions.Changes(AFile);
  finally
    Insertions.Free;
    Source.Free;
  end;
end;

end.
