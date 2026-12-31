{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Errors the compiler would report, found without it: names without a declaration and calls with a number of
// arguments no declaration accepts. A finding is made only where everything that could declare the name is known.
unit BadgerMemory.Diagnose;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections,
  System.Generics.Defaults, BadgerMemory.Workspace, BadgerMemory.Model;

type
  TProblem = record
    Line, Col, Len: Integer;
    Rule, Message: string;
  end;

// The file must have been parsed without errors, else nothing is reported.
function Diagnose(AWorkspace: TWorkspace; const AFile: string): TArray<TProblem>;
// The first used unit that cannot be read, empty if all can. Diagnose says nothing about such a file.
function UnknownUnit(AWorkspace: TWorkspace; const AFile: string): string;

implementation

uses
  System.StrUtils, BadgerMemory.Ast, BadgerMemory.Resolver, BadgerMemory.Dfm, BadgerMemory.TypeRules,
  BadgerMemory.Preprocessor, BadgerMemory.Lexer;

function IsKeyword(const AName: string): Boolean;
begin
  var Lexer := TLexer.Create(AName);
  try
    Result := Lexer.Next.Keyword <> kwNone;
  finally
    Lexer.Free;
  end;
end;

type
  // Groups of types between which the compiler does not convert by itself.
  TGroup = (tgOther, tgInteger, tgFloat, tgBoolean, tgChar, tgString);

const
  GroupNames: array[TGroup] of string = ('', 'Integer', 'Extended', 'Boolean', 'Char', 'string');

function GroupOfName(const AName: string): TGroup;
begin
  if MatchText(AName, ['Integer', 'Cardinal', 'Byte', 'Word', 'ShortInt', 'SmallInt', 'Int64', 'UInt64', 'NativeInt',
    'NativeUInt', 'LongInt', 'LongWord']) then
    Result := tgInteger
  else if MatchText(AName, ['Double', 'Single', 'Extended']) then
    Result := tgFloat
  else if SameText(AName, 'Boolean') then
    Result := tgBoolean
  else if MatchText(AName, ['Char', 'WideChar', 'AnsiChar']) then
    Result := tgChar
  else if MatchText(AName, ['string', 'UnicodeString', 'AnsiString']) then
    Result := tgString
  else
    Result := tgOther;
end;

// Only literals and plain names are judged: the type of a computed value is not certain enough.
function GroupOfValue(ANode: TNode; AType: TVal): TGroup;
begin
  Result := tgOther;
  case ANode.Kind of
    nkNumber:
      if ANode.Name.StartsWith('$') or ANode.Name.StartsWith('%') or
        (ANode.Name.IndexOfAny(['.', 'e', 'E']) < 0) then
        Result := tgInteger
      else
        Result := tgFloat;
    nkString:
      // One character, also a doubled quote, is a Char; a string takes it as well.
      if (ANode.Name.StartsWith('''')) and (ANode.Name.IndexOf('#') < 0) then
        if (ANode.Name.Length = 3) or (ANode.Name = '''''''''') then
          Result := tgChar
        else if ANode.Name.Length > 4 then
          Result := tgString;
    nkIdentifier, nkMember:
      if (AType <> nil) and (AType.Kind = vtBuiltin) then
        Result := GroupOfName(AType.Name);
  end;
end;

function Fits(ATarget, AValue: TGroup): Boolean;
begin
  Result := (ATarget = tgOther) or (AValue = tgOther) or (ATarget = AValue) or
    (ATarget = tgFloat) and (AValue = tgInteger) or (ATarget = tgString) and (AValue = tgChar);
end;

// Two classes of which neither is derived from the other.
function Unrelated(AResolver: TResolver; ATarget, AValue: TSymbol): Boolean;
begin
  Result := False;
  if (ATarget.Kind <> skClass) or (AValue.Kind <> skClass) or (ATarget.GenericParams <> nil) or
    (AValue.GenericParams <> nil) or SameText(ATarget.Name, AValue.Name) or not AResolver.IsComplete(AValue) then
    Exit;
  for var Base in AResolver.Ancestors(AValue) do
    if SameText(Base.Name, ATarget.Name) then
      Exit;
  Result := True;
end;

// Declarations read from a compiled unit can lack defaults of parameters.
function FromCompiled(ASymbol: TSymbol): Boolean;
begin
  Result := (ASymbol.Owner <> nil) and ContainsText(ASymbol.Owner.FileName, '\BadgerMemory\dcu\');
end;

// The values of an enumeration declared inside a record or class are visible without its name.
function NestedValue(AWorkspace: TWorkspace; AModel: TUnitModel; const AName: string): Boolean;
begin
  for var Name in AModel.UsesInterface + AModel.UsesImplementation + [AModel.Name] do
  begin
    var Used := AWorkspace.ModelOfUnit(Name);
    if Used <> nil then
      for var Item in Used.Symbols do
        if (Item.Kind = skEnumValue) and SameText(Item.Name, AName) then
          Exit(True);
  end;
  Result := False;
end;

function UnknownUnit(AWorkspace: TWorkspace; const AFile: string): string;
begin
  Result := '';
  var Model := AWorkspace.ModelOfFile(AFile);
  if Model <> nil then
    for var Name in Model.UsesInterface + Model.UsesImplementation do
    begin
      var Path := AWorkspace.FileOfUnit(Name);
      if (Path = '') or (AWorkspace.ModelOfFile(Path) = nil) then
        Exit(Name);
    end;
end;

function Accepts(ARoutine: TSymbol; ACount: Integer): Boolean;
begin
  Result := (ACount >= ARoutine.RequiredParamCount) and (ACount <= ARoutine.ParamCount);
end;

// Whether a declaration of the name, in the type and its ancestors or in the units, takes that many arguments.
function SomeAccepts(AWorkspace: TWorkspace; AResolver: TResolver; AModel: TUnitModel; ASymbol: TSymbol;
  ACount: Integer): Boolean;

  function InList(AList: TList<TSymbol>): Boolean;
  begin
    if AList <> nil then
      for var Item in AList do
        // Anything that is no routine could be called in its own way.
        if not Item.IsRoutine or Accepts(Item, ACount) or FromCompiled(Item) then
          Exit(True);
    Result := False;
  end;

begin
  if Accepts(ASymbol, ACount) or FromCompiled(ASymbol) then
    Exit(True);
  var Scope := ASymbol.Parent;
  if (Scope <> nil) and (Scope.Kind in [skClass, skRecord, skInterface, skObject, skHelper]) then
  begin
    if not AResolver.IsComplete(Scope) or InList(Scope.MembersNamed(ASymbol.Name)) then
      Exit(True);
    for var Base in AResolver.Ancestors(Scope) do
      if InList(Base.MembersNamed(ASymbol.Name)) then
        Exit(True);
    Exit(False);
  end;
  // The parameters of local routines are not recorded.
  if (Scope <> nil) and (Scope.Kind <> skUnit) then
    Exit(True);
  if InList(AModel.Interface_.Named(ASymbol.Name)) or InList(AModel.Implementation_.Named(ASymbol.Name)) then
    Exit(True);
  for var Name in AModel.UsesInterface + AModel.UsesImplementation + ['System'] do
  begin
    var Used := AWorkspace.ModelOfUnit(Name);
    if (Used <> nil) and InList(Used.Interface_.Named(ASymbol.Name)) then
      Exit(True);
  end;
  Result := False;
end;

function Diagnose(AWorkspace: TWorkspace; const AFile: string): TArray<TProblem>;
var
  Resolver: TResolver;
  List: TList<TProblem>;
  Model: TUnitModel;
  Add: TProc<TNode, string, string>;
  PointsAhead: TFunc<TNode, Boolean>;

begin
  Result := nil;
  if IsFormFile(AFile) then
    Exit;
  // A build for Windows never compiles the API units of other platforms.
  var Platform := AWorkspace.Settings.Platform;
  if ((Platform = '') or StartsText('Win', Platform)) and
    (StartsText('Posix.', ExtractFileName(AFile)) or StartsText('Macapi.', ExtractFileName(AFile)) or
    StartsText('iOSapi.', ExtractFileName(AFile)) or StartsText('Androidapi.', ExtractFileName(AFile)) or
    StartsText('Linuxapi.', ExtractFileName(AFile))) then
    Exit;
  Model := AWorkspace.ModelWithTree(AFile);
  if (Model = nil) or (Model.Parsed.Source.Diagnostics.Count > 0) or
    // The run-time library of FreePascal is not part of the project.
    (DetectDialect(AWorkspace.TextOf(AFile), AFile) = dlFpc) or (UnknownUnit(AWorkspace, AFile) <> '') then
    Exit;
  List := TList<TProblem>.Create;
  Resolver := TResolver.Create(AWorkspace);
  var Facts := TWalkFacts.Create;
  var Lines := TStringList.Create;
  try
    Lines.Text := AWorkspace.TextOf(AFile);
    PointsAhead :=
      function(ANode: TNode): Boolean
      begin
        Result := (ANode.Line <= Lines.Count) and Copy(Lines[ANode.Line - 1], 1, ANode.Col - 1).TrimRight.EndsWith('^');
      end;
    Add :=
      procedure(ANode: TNode; ARule, AMessage: string)
      var
        Item: TProblem;
      begin
        Item.Line := ANode.Line;
        Item.Col := ANode.Col;
        Item.Len := Length(ANode.Name);
        Item.Rule := ARule;
        Item.Message := AMessage;
        List.Add(Item);
      end;
    Resolver.OnUnresolved :=
      procedure(ANode: TNode)
      begin
        if (ANode.FileIndex = 0) and (ANode.Name <> '') and (Pos('.', ANode.Name) = 0) and Resolver.MissIsCertain and
          // "TParallel.For" is declared as "&For".
          not IsKeyword(ANode.Name) and not ANode.Name.StartsWith('&') and
          // "PItem = ^TItem" may name a type that follows.
          not PointsAhead(ANode) and
          not NestedValue(AWorkspace, Model, ANode.Name) then
          Add(ANode, 'undeclared-identifier', Format('Undeclared identifier: ''%s''', [ANode.Name]));
      end;
    Resolver.OnCall :=
      procedure(ANode: TNode; ASymbol: TSymbol; AArguments: Integer)
      begin
        if (ANode.FileIndex = 0) and ASymbol.IsRoutine and not TResolver.IsIntrinsic(ASymbol.Name) and
          ((ASymbol.ParamCount > 0) or not (sfFunction in ASymbol.Flags)) and not SomeAccepts(AWorkspace, Resolver, Model, ASymbol, AArguments) then
          Add(ANode, 'argument-count', Format('''%s'' does not take %d arguments', [ASymbol.Name, AArguments]));
      end;
    Resolver.OnAssign :=
      procedure(ATarget, AValue: TNode; ATargetType, AValueType: TVal)
      var
        Wanted, Given: string;
      begin
        if (AValue.FileIndex <> 0) or (ATargetType = nil) or not (ATarget.Kind in [nkIdentifier, nkMember]) then
          Exit;
        Wanted := '';
        Given := '';
        if ATargetType.Kind = vtBuiltin then
        begin
          var Group := GroupOfValue(AValue, AValueType);
          if not Fits(GroupOfName(ATargetType.Name), Group) then
          begin
            Wanted := ATargetType.Name;
            Given := GroupNames[Group];
          end;
        end
        else if (ATargetType.Kind = vtInstance) and (ATargetType.Symbol <> nil) and (AValueType <> nil) and
          (AValue.Kind in [nkIdentifier, nkMember]) and (AValueType.Kind = vtInstance) and
          (AValueType.Symbol <> nil) and Unrelated(Resolver, ATargetType.Symbol, AValueType.Symbol) then
        begin
          Wanted := ATargetType.Symbol.Name;
          Given := AValueType.Symbol.Name;
        end;
        if Wanted <> '' then
          Add(AValue, 'incompatible-types', Format('Incompatible types: ''%s'' and ''%s''', [Wanted, Given]));
      end;
    // A member that a built-in type does not have; only a helper could declare it.
    Resolver.OnUnknownMember :=
      procedure(ANode: TNode)
      begin
        // Only for a variable declared as a plain number or Boolean: strings and characters have many helpers.
        if (ANode.FileIndex = 0) and Resolver.MissIsCertain and (ANode.Count > 0) and
          (ANode[0].Kind = nkIdentifier) and not ANode.Name.StartsWith('&') and
          MatchText(DeclaredTypeName(Facts.SymbolAt(ANode[0])),
            ['Integer', 'Cardinal', 'Byte', 'Word', 'Int64', 'UInt64', 'Boolean']) then
          Add(ANode, 'undeclared-identifier', Format('Undeclared identifier: ''%s''', [ANode.Name]));
      end;
    Resolver.OnEvaluated :=
      procedure(ANode: TNode; AValue: TVal)
      begin
        Facts.Types.AddOrSetValue(ANode, AValue);
      end;
    Resolver.Walk(Model,
      procedure(const AItem: TOccurrence)
      begin
        if AItem.FileIndex = 0 then
          Facts.Symbols.AddOrSetValue(TWalkFacts.Position(AItem.Line, AItem.Col), AItem.Symbol);
      end);
    CheckTypes(AWorkspace, Resolver, Model, Facts,
      procedure(ANode: TNode; const ARule, AMessage: string)
      begin
        if ANode.FileIndex <> 0 then
          Exit;
        // One message for a place; the earlier checks are the more precise ones.
        for var Item in List do
          if (Item.Line = ANode.Line) and (Item.Col = ANode.Col) then
            Exit;
        Add(ANode, ARule, AMessage);
      end);
    List.Sort(TComparer<TProblem>.Construct(
      function(const ALeft, ARight: TProblem): Integer
      begin
        Result := ALeft.Line - ARight.Line;
        if Result = 0 then
          Result := ALeft.Col - ARight.Col;
      end));
    Result := List.ToArray;
  finally
    Facts.Free;
    Resolver.Free;
    List.Free;
    Lines.Free;
  end;
end;

end.
