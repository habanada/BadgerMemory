{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Errors that need the types of a walk over a unit: operands, conditions and arguments that do not fit, calls with
// too few arguments, unknown enumeration values, "override" without a base method and interface methods that are
// missing. Only literals and declared variables are judged; the type of a computed value is not certain enough.
unit BadgerMemory.TypeRules;

interface

uses
  System.SysUtils, System.Generics.Collections, BadgerMemory.Ast, BadgerMemory.Workspace, BadgerMemory.Model,
  BadgerMemory.Resolver;

type
  TRuleProc = reference to procedure(ANode: TNode; const ARule, AMessage: string);

  // What a walk of the resolver tells about the nodes of a unit.
  TWalkFacts = class
  public
    Types: TDictionary<TNode, TVal>;
    Symbols: TDictionary<Int64, TSymbol>;
    constructor Create;
    destructor Destroy; override;
    class function Position(ALine, ACol: Integer): Int64; static;
    function SymbolAt(ANode: TNode): TSymbol;
  end;

procedure CheckTypes(AWorkspace: TWorkspace; AResolver: TResolver; AModel: TUnitModel; AFacts: TWalkFacts;
  const AAdd: TRuleProc);

// The type a declaration names in so many words, empty otherwise. What a walk infers can be wrong for generic and
// untyped declarations.
function DeclaredTypeName(ASymbol: TSymbol): string;

implementation

uses
  System.StrUtils;

type
  // Kinds of values between which no operator and no parameter converts.
  TClass_ = (kUnknown, kInteger, kFloat, kBoolean, kChar, kString, kNil, kObject);

const
  Names: array[TClass_] of string = ('', 'Integer', 'Extended', 'Boolean', 'Char', 'string', 'Pointer', '');

constructor TWalkFacts.Create;
begin
  inherited;
  Types := TDictionary<TNode, TVal>.Create;
  Symbols := TDictionary<Int64, TSymbol>.Create;
end;

destructor TWalkFacts.Destroy;
begin
  Symbols.Free;
  Types.Free;
  inherited;
end;

class function TWalkFacts.Position(ALine, ACol: Integer): Int64;
begin
  Result := Int64(ALine) * 100000 + ACol;
end;

function TWalkFacts.SymbolAt(ANode: TNode): TSymbol;
begin
  if (ANode.FileIndex <> 0) or not Symbols.TryGetValue(Position(ANode.Line, ANode.Col), Result) then
    Result := nil;
end;

function ClassOfName(const AName: string): TClass_;
begin
  if MatchText(AName, ['Integer', 'Cardinal', 'Byte', 'Word', 'ShortInt', 'SmallInt', 'Int64', 'UInt64', 'NativeInt',
    'NativeUInt', 'LongInt', 'LongWord']) then
    Result := kInteger
  else if MatchText(AName, ['Double', 'Single', 'Extended']) then
    Result := kFloat
  else if SameText(AName, 'Boolean') then
    Result := kBoolean
  else if MatchText(AName, ['Char', 'WideChar', 'AnsiChar']) then
    Result := kChar
  else if MatchText(AName, ['string', 'UnicodeString', 'AnsiString']) then
    Result := kString
  else
    Result := kUnknown;
end;

// Numbers and texts do not mix, and a Boolean mixes with neither.
function Clash(ALeft, ARight: TClass_): Boolean;

  function Family(AClass: TClass_): Integer;
  begin
    case AClass of
      kInteger, kFloat:
        Result := 1;
      kChar, kString:
        Result := 2;
      kBoolean:
        Result := 3;
    else
      Result := 0;
    end;
  end;

begin
  Result := (Family(ALeft) > 0) and (Family(ARight) > 0) and (Family(ALeft) <> Family(ARight));
end;

// Whether a value of one kind can be handed to a parameter of another.
function Fits(ATarget, AValue: TClass_): Boolean;
begin
  Result := (ATarget = kUnknown) or (AValue = kUnknown) or (ATarget = AValue) or
    (ATarget = kFloat) and (AValue = kInteger) or (ATarget = kString) and (AValue = kChar);
end;

function DeclaredTypeName(ASymbol: TSymbol): string;
begin
  Result := '';
  // The type of an untyped constant is inferred from its value.
  if (ASymbol <> nil) and (ASymbol.Kind in [skVar, skLocal, skField, skParam, skConst, skProperty]) and
    ((ASymbol.Kind <> skConst) or (ASymbol.Signature.IndexOf(':') >= 0)) and
    (ASymbol.TypeRef <> nil) and (ASymbol.TypeRef.Form = tfNamed) and (ASymbol.TypeRef.Args = nil) then
    Result := ASymbol.TypeRef.Name;
end;

type
  TChecker = class
  private
    FWorkspace: TWorkspace;
    FResolver: TResolver;
    FModel: TUnitModel;
    FFacts: TWalkFacts;
    FAdd: TRuleProc;
    // The class of the method that is being visited.
    FClass: TSymbol;
    // The kind of an expression whose type is certain.
    function Certain(ANode: TNode): TClass_;
    function IsCompiled(ASymbol: TSymbol): Boolean;
    function Candidates(ASymbol: TSymbol): Integer;
    procedure Condition(ANode: TNode);
    procedure Operands(ANode: TNode);
    procedure Arguments(ANode: TNode);
    procedure Assignment(ANode: TNode; const ARoutines: string);
    procedure BareCall(ANode: TNode);
    procedure EnumValue(ANode: TNode);
    procedure CaseLabels(ANode: TNode);
    procedure Inherited_(ANode: TNode);
  public
    procedure Visit(ANode: TNode; const ARoutines: string);
    procedure Classes;
  end;

function TChecker.Certain(ANode: TNode): TClass_;
var
  Value: TVal;
begin
  Result := kUnknown;
  case ANode.Kind of
    nkNumber:
      if ANode.Name.StartsWith('$') or ANode.Name.StartsWith('%') or (ANode.Name.IndexOfAny(['.', 'e', 'E']) < 0) then
        Result := kInteger
      else
        Result := kFloat;
    nkString:
      // One character, also a doubled quote, is a Char; control characters are left alone.
      if ANode.Name.StartsWith('''') and (ANode.Name.IndexOf('#') < 0) then
        if (ANode.Name.Length = 3) or (ANode.Name = '''''''''') then
          Result := kChar
        else if ANode.Name.Length > 3 then
          Result := kString;
    nkNil:
      Result := kNil;
    nkParen:
      Result := Certain(ANode[0]);
    nkIndex:
      // An element of a text is a character.
      // An indexed property of type string gives a string, so properties are left out.
      if (ANode.Count = 2) and (ANode[0].Kind in [nkIdentifier, nkMember]) then
      begin
        var Symbol := FFacts.SymbolAt(ANode[0]);
        if (Symbol <> nil) and (Symbol.Kind <> skProperty) and (ClassOfName(DeclaredTypeName(Symbol)) = kString) then
          Result := kChar;
      end;
    nkIdentifier, nkMember:
      begin
        var Symbol := FFacts.SymbolAt(ANode);
        if (Symbol = nil) and MatchText(ANode.Name, ['True', 'False']) and (ANode.Kind = nkIdentifier) then
          Exit(kBoolean);
        if (Symbol = nil) or not (Symbol.Kind in [skVar, skLocal, skField, skParam, skConst, skProperty]) then
          Exit;
        Result := ClassOfName(DeclaredTypeName(Symbol));
        if (Result = kUnknown) and FFacts.Types.TryGetValue(ANode, Value) and (Value <> nil) and
          (Value.Kind = vtInstance) and (Value.Symbol <> nil) and (Value.Symbol.Kind = skClass) then
          Result := kObject;
      end;
  end;
end;

// Declarations read from a compiled unit can lack parameters, defaults and members.
function TChecker.IsCompiled(ASymbol: TSymbol): Boolean;
begin
  Result := (ASymbol.Owner <> nil) and ContainsText(ASymbol.Owner.FileName, '\BadgerMemory\dcu\');
end;

// How many routines a name can stand for, in the type and its ancestors or in the units.
function TChecker.Candidates(ASymbol: TSymbol): Integer;
var
  Count: Integer;

  procedure Add(AList: TList<TSymbol>);
  begin
    if AList <> nil then
      for var Item in AList do
        // Anything that is no routine could be called in its own way.
        // An "overload" says that there are others, which may be out of sight.
        if not Item.IsRoutine or IsCompiled(Item) or (sfOverload in Item.Flags) then
          Inc(Count, 2)
        else
          Inc(Count);
  end;

begin
  Count := 0;
  var Scope := ASymbol.Parent;
  if (Scope <> nil) and (Scope.Kind in [skClass, skRecord, skInterface, skObject, skHelper]) then
  begin
    if not FResolver.IsComplete(Scope) then
      Exit(2);
    Add(Scope.MembersNamed(ASymbol.Name));
    // An overridden method is the same routine again, unless an ancestor overloads it.
    if (Count = 1) and not (sfOverride in ASymbol.Flags) then
      Exit(1);
    for var Base in FResolver.Ancestors(Scope) do
      Add(Base.MembersNamed(ASymbol.Name));
    Exit(Count);
  end;
  if (Scope = nil) or (Scope.Kind <> skUnit) then
    Exit(2);
  if Scope = FModel.UnitSymbol then
  begin
    Add(FModel.Interface_.Named(ASymbol.Name));
    Add(FModel.Implementation_.Named(ASymbol.Name));
  end;
  for var Name in FModel.UsesInterface + FModel.UsesImplementation + ['System'] do
  begin
    var Used := FWorkspace.ModelOfUnit(Name);
    if Used <> nil then
      Add(Used.Interface_.Named(ASymbol.Name));
  end;
  Result := Count;
end;

procedure TChecker.Condition(ANode: TNode);
begin
  var Found := Certain(ANode);
  if Found in [kInteger, kFloat, kChar, kString, kNil, kObject] then
    FAdd(ANode, 'boolean-expected', 'The condition is not a Boolean');
end;

procedure TChecker.Operands(ANode: TNode);
begin
  if (ANode.Count < 2) or
    not MatchStr(ANode.Name, ['+', '-', '*', '/', 'div', 'mod', 'and', 'or', 'xor', '=', '<>', '<', '>', '<=', '>=']) then
    Exit;
  var Left := Certain(ANode[0]);
  var Right := Certain(ANode[1]);
  if Clash(Left, Right) then
    FAdd(ANode[1], 'incompatible-types', Format('Incompatible types: ''%s'' and ''%s''', [Names[Left], Names[Right]]));
end;

// Literals and variables against the parameters of a routine that only one declaration can mean.
procedure TChecker.Arguments(ANode: TNode);
begin
  var Callee := ANode[0];
  if not (Callee.Kind in [nkIdentifier, nkMember]) then
    Exit;
  var Symbol := FFacts.SymbolAt(Callee);
  if (Symbol = nil) or not Symbol.IsRoutine or (Symbol.Members = nil) or (Symbol.GenericParams <> nil) or
    TResolver.IsIntrinsic(Symbol.Name) or (Candidates(Symbol) <> 1) then
    Exit;
  var Index := 0;
  for var Param in Symbol.Members do
  begin
    if Param.Kind <> skParam then
      Continue;
    Inc(Index);
    if Index >= ANode.Count then
      Break;
    var Argument := ANode[Index];
    var Given := Certain(Argument);
    if (Given = kUnknown) or (Param.TypeRef = nil) or (Param.TypeRef.Form <> tfNamed) then
      Continue;
    var Wanted := FResolver.TypeOfSymbol(Param, nil);
    if (Wanted = nil) or (Wanted.Kind <> vtBuiltin) then
      Continue;
    var Target := ClassOfName(Wanted.Name);
    if not Fits(Target, Given) and (Given <> kObject) then
      FAdd(Argument, 'incompatible-types',
        Format('Incompatible types: ''%s'' and ''%s''', [Wanted.Name, Names[Given]]))
    else if (Argument.Kind in [nkNumber, nkString, nkNil]) and
      (Param.Signature.StartsWith('var ') or Param.Signature.StartsWith('out ')) then
      FAdd(Argument, 'not-assignable', Format('A constant cannot be passed to the parameter "%s"', [Param.Name]));
  end;
end;

// ARoutines holds the names of the surrounding routines, each closed by ";".
procedure TChecker.Assignment(ANode: TNode; const ARoutines: string);
begin
  if ANode.Count <> 2 then
    Exit;
  var Target := ANode[0];
  var Source := ANode[1];
  if Target.Kind in [nkIdentifier, nkMember] then
  begin
    var Symbol := FFacts.SymbolAt(Target);
    // The name of a function inside itself stands for its result.
    if (Symbol <> nil) and Symbol.IsRoutine and not ContainsText(ARoutines, ';' + Symbol.Name + ';') and
      not IsCompiled(Symbol) then
      FAdd(Target, 'not-assignable', Format('"%s" is a routine and cannot be assigned', [Symbol.Name]));
  end;
  if not (Target.Kind in [nkIdentifier, nkMember]) then
    Exit;
  var TypeName := DeclaredTypeName(FFacts.SymbolAt(Target));
  if ClassOfName(TypeName) = kUnknown then
    Exit;
  if Source.Kind = nkNil then
    FAdd(Source, 'incompatible-types', Format('Incompatible types: ''%s'' and ''Pointer''', [TypeName]))
  else if Source.Kind in [nkIdentifier, nkMember] then
  begin
    var Symbol := FFacts.SymbolAt(Source);
    if (Symbol <> nil) and (Symbol.Kind in [skRoutine, skMethod]) and not (sfFunction in Symbol.Flags) and
      not IsCompiled(Symbol) and (Candidates(Symbol) = 1) then
      FAdd(Source, 'incompatible-types', Format('''%s'' is a procedure and has no value', [Symbol.Name]));
  end;
end;

// A statement that only names a routine calls it without arguments.
procedure TChecker.BareCall(ANode: TNode);
begin
  if not (ANode.Kind in [nkIdentifier, nkMember]) then
    Exit;
  var Symbol := FFacts.SymbolAt(ANode);
  if (Symbol = nil) or not (Symbol.Kind in [skRoutine, skMethod]) or (Symbol.RequiredParamCount = 0) or
    TResolver.IsIntrinsic(Symbol.Name) or IsCompiled(Symbol) or (Candidates(Symbol) <> 1) then
    Exit;
  FAdd(ANode, 'argument-count', Format('''%s'' does not take %d arguments', [Symbol.Name, 0]));
end;

// "TColor.gamma" behind the name of an enumeration.
procedure TChecker.EnumValue(ANode: TNode);
var
  Value: TVal;
begin
  var Base := ANode[0];
  if not (Base.Kind in [nkIdentifier, nkMember]) or (FFacts.SymbolAt(ANode) <> nil) then
    Exit;
  var Symbol := FFacts.SymbolAt(Base);
  if (Symbol = nil) or not FFacts.Types.TryGetValue(Base, Value) or (Value = nil) or (Value.Kind <> vtMeta) or
    (Value.Symbol = nil) or (Value.Symbol.Kind <> skEnum) or (Value.Symbol.Members = nil) or
    not (Symbol.Kind in [skEnum, skType]) or IsCompiled(Value.Symbol) then
    Exit;
  // A record helper can give an enumeration further members; the walk would have found them.
  // A value named like a reserved word is declared as "&In".
  if (Value.Symbol.FindMember(ANode.Name) = nil) and (Value.Symbol.FindMember('&' + ANode.Name) = nil) then
    FAdd(ANode, 'undeclared-identifier', Format('Undeclared identifier: ''%s''', [ANode.Name]));
end;

procedure TChecker.CaseLabels(ANode: TNode);
begin
  if ANode.Count < 2 then
    Exit;
  var Selector := Certain(ANode[0]);
  if Selector in [kString, kFloat, kObject] then
  begin
    FAdd(ANode[0], 'incompatible-types', 'A case needs an ordinal value');
    Exit;
  end;
  if not (Selector in [kInteger, kChar, kBoolean]) then
    Exit;
  for var I := 1 to ANode.Count - 1 do
    if ANode[I].Kind = nkCaseBranch then
      for var J := 0 to ANode[I].Count - 1 do
      begin
        var Item := ANode[I][J];
        if not (Item.Kind in [nkNumber, nkString]) then
          Continue;
        var Found := Certain(Item);
        if (Found <> kUnknown) and (Found <> Selector) then
          FAdd(Item, 'incompatible-types',
            Format('Incompatible types: ''%s'' and ''%s''', [Names[Selector], Names[Found]]));
      end;
end;

// "inherited Name" without such a name above. Only where every ancestor is declared in this unit or in System.
procedure TChecker.Inherited_(ANode: TNode);
begin
  if (ANode.Count = 0) or (FClass = nil) or (FClass.Kind <> skClass) or (FClass.GenericParams <> nil) or
    not FResolver.IsComplete(FClass) then
    Exit;
  var Target := ANode[0];
  while (Target.Kind in [nkCall, nkGeneric]) and (Target.Count > 0) do
    Target := Target[0];
  if Target.Kind <> nkIdentifier then
    Exit;
  // "TFoo" beside "TFoo<T>": the method may belong to the other one.
  for var Part in [FModel.Interface_, FModel.Implementation_] do
  begin
    var Same := Part.Named(FClass.Name);
    if (Same <> nil) and (Same.Count > 1) then
      Exit;
  end;
  var Bases := FResolver.Ancestors(FClass);
  if Length(Bases) = 0 then
    Exit;
  for var Base in Bases do
    if (Base.GenericParams <> nil) or ((Base.Owner <> FModel) and not SameText(Base.Owner.Name, 'System')) or
      (Base.FindMember(Target.Name) <> nil) then
      Exit;
  FAdd(Target, 'undeclared-identifier', Format('Undeclared identifier: ''%s''', [Target.Name]));
end;

procedure TChecker.Visit(ANode: TNode; const ARoutines: string);
begin
  var Routines := ARoutines;
  var Saved := FClass;
  case ANode.Kind of
    // A name inside can belong to the value of the statement, which is not always known.
    nkWith:
      Exit;
    nkRoutine:
      begin
        var Dot := ANode.Name.LastIndexOf('.');
        Routines := Routines + ANode.Name.Substring(Dot + 1) + ';';
        if Dot > 0 then
          FClass := FResolver.TypeNamed(FModel, ANode.Name.Substring(0, Dot));
      end;
    nkInherited:
      Inherited_(ANode);
    nkIf, nkWhile:
      if ANode.Count > 0 then
        Condition(ANode[0]);
    nkRepeat:
      if ANode.Count > 1 then
        Condition(ANode[1]);
    nkBinary:
      Operands(ANode);
    nkCall:
      if ANode.Count > 0 then
        Arguments(ANode);
    nkAssign:
      Assignment(ANode, Routines);
    nkExpressionStatement:
      if ANode.Count > 0 then
        BareCall(ANode[0]);
    nkMember:
      EnumValue(ANode);
    nkCase:
      CaseLabels(ANode);
    nkRaise:
      if (ANode.Count > 0) and (Certain(ANode[0]) in [kInteger, kFloat, kBoolean, kChar, kString]) then
        FAdd(ANode[0], 'class-type-expected', 'Only an object can be raised');
  end;
  for var I := 0 to ANode.Count - 1 do
    Visit(ANode[I], Routines);
  FClass := Saved;
end;

// "override" needs a virtual method above, and a class needs every method of its interfaces.
procedure TChecker.Classes;

  // Names under which the class hands out interface methods without declaring them.
  procedure Provided(ANode: TNode; AResolved, ADelegated: TDictionary<string, Boolean>);
  begin
    if ANode = nil then
      Exit;
    if ANode.Kind = nkResolution then
      AResolved.AddOrSetValue(LowerCase(ANode.Name.Substring(ANode.Name.LastIndexOf('.') + 1)), True);
    for var I := 0 to ANode.Count - 1 do
      if (ANode.Kind = nkSpecifier) and (ANode.Name = 'implements') then
      begin
        var Name := ANode[I].Name;
        ADelegated.AddOrSetValue(LowerCase(Name.Substring(Name.LastIndexOf('.') + 1)), True);
      end
      else
        Provided(ANode[I], AResolved, ADelegated);
  end;

  procedure Overrides(AClass: TSymbol; const ABases: TArray<TSymbol>);
  begin
    if AClass.Members = nil then
      Exit;
    for var Member in AClass.Members do
    begin
      if not Member.IsRoutine or (Member.Node = nil) or not Member.Node.HasDirective('override') then
        Continue;
      var Found := False;
      var Virtual_ := False;
      for var Base in ABases do
      begin
        var List := Base.MembersNamed(Member.Name);
        if List <> nil then
          for var Item in List do
          begin
            Found := True;
            Virtual_ := Virtual_ or (Item.Flags * [sfVirtual, sfOverride, sfAbstract] <> []) or
              (Item.Node <> nil) and Item.Node.HasDirective('message');
          end;
      end;
      if not Found then
        FAdd(Member.Node, 'override-without-base', Format('No ancestor has a method "%s"', [Member.Name]))
      else if not Virtual_ then
        FAdd(Member.Node, 'override-without-base', Format('"%s" is not virtual in the ancestor', [Member.Name]));
    end;
  end;

  procedure Interfaces(AClass: TSymbol; const ABases: TArray<TSymbol>);
  var
    Resolved, Delegated: TDictionary<string, Boolean>;

    function Has(const AName: string): Boolean;
    begin
      Result := AClass.FindMember(AName) <> nil;
      for var Base in ABases do
        Result := Result or (Base.FindMember(AName) <> nil);
    end;

  begin
    Resolved := TDictionary<string, Boolean>.Create;
    Delegated := TDictionary<string, Boolean>.Create;
    try
      Provided(AClass.Node, Resolved, Delegated);
      for var Base in ABases do
        Provided(Base.Node, Resolved, Delegated);
      for var Ref in AClass.Ancestors do
      begin
        var Contract := FResolver.TypeNamed(FModel, Ref.Name);
        if (Contract = nil) or (Contract.Kind <> skInterface) or Delegated.ContainsKey(LowerCase(Contract.Name)) or
          not FResolver.IsComplete(Contract) then
          Continue;
        for var Part in [Contract] + FResolver.Ancestors(Contract) do
          if Part.Members <> nil then
            for var Method in Part.Members do
              if Method.IsRoutine and not IsCompiled(Method) and not Resolved.ContainsKey(LowerCase(Method.Name)) and
                not Has(Method.Name) then
              begin
                FAdd(AClass.Node, 'interface-method-missing',
                  Format('%s lacks the method %s.%s', [AClass.Name, Part.Name, Method.Name]));
                Resolved.Add(LowerCase(Method.Name), True);
              end;
      end;
    finally
      Delegated.Free;
      Resolved.Free;
    end;
  end;

begin
  for var Symbol in FModel.Symbols do
  begin
    if (Symbol.Kind <> skClass) or (Symbol.FileIndex <> 0) or (Symbol.Node = nil) or
      not FResolver.IsComplete(Symbol) then
      Continue;
    var Bases := FResolver.Ancestors(Symbol);
    // A compiled ancestor can lack members.
    var Compiled := False;
    for var Base in Bases do
      Compiled := Compiled or IsCompiled(Base);
    if Compiled then
      Continue;
    Overrides(Symbol, Bases);
    if Symbol.Ancestors <> nil then
      Interfaces(Symbol, Bases);
  end;
end;

procedure CheckTypes(AWorkspace: TWorkspace; AResolver: TResolver; AModel: TUnitModel; AFacts: TWalkFacts;
  const AAdd: TRuleProc);
var
  Checker: TChecker;
begin
  Checker := TChecker.Create;
  try
    Checker.FWorkspace := AWorkspace;
    Checker.FResolver := AResolver;
    Checker.FModel := AModel;
    Checker.FFacts := AFacts;
    Checker.FAdd := AAdd;
    Checker.Visit(AModel.Parsed.Root, ';');
    Checker.Classes;
  finally
    Checker.Free;
  end;
end;

end.
