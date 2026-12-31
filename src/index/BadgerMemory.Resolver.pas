{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Finds out which declaration every name of a unit stands for, following the lookup order of the compiler:
// local scopes, "with", the class with its ancestors and helpers, the unit, the used units from last to first,
// and System. It also tells which names are visible at a position.
unit BadgerMemory.Resolver;

interface

uses
  System.SysUtils, System.Math, System.Classes, System.Generics.Collections, BadgerMemory.Ast, BadgerMemory.Model,
  BadgerMemory.Workspace;

type
  TValKind = (vtNone, vtInstance, vtMeta, vtArray, vtPointer, vtSet, vtProc, vtClassOf, vtBuiltin, vtUnit);

  // The type of an expression.
  TVal = class
  public
    Kind: TValKind;
    Symbol: TSymbol;     // the declared type of vtInstance and vtMeta
    Name: string;        // of vtBuiltin and vtUnit
    Element: TVal;       // element of an array or set, pointee, result of a procedural type
    Bindings: TDictionary<string, TVal>;   // generic parameters, lower case
    destructor Destroy; override;
    function Text: string;
  end;

  TOccurrence = record
    Line, Col, Len, FileIndex: Integer;
    Symbol: TSymbol;
    Container: TSymbol;   // the routine around it, or the unit
    IsDeclaration: Boolean;
    IsCall: Boolean;
    IsWrite: Boolean;
  end;

  TOccurrenceProc = reference to procedure(const AOccurrence: TOccurrence);
  TCallProc = reference to procedure(ANode: TNode; ASymbol: TSymbol; AArguments: Integer);
  TAssignProc = reference to procedure(ATarget, AValue: TNode; ATargetType, AValueType: TVal);
  TEvaluatedProc = reference to procedure(ANode: TNode; AValue: TVal);

  // What is visible at a position.
  TContext = record
    Model: TUnitModel;
    Locals: TArray<TSymbol>;
    ClassSymbol: TSymbol;
    Routine: TSymbol;
    Withs: TArray<TVal>;
  end;

  TResolver = class
  private
    FWorkspace: TWorkspace;
    FVals: TObjectList<TVal>;
    FPool: TObjectList<TSymbol>;
    FPoolRefs: TObjectList<TTypeRef>;
    FUnits: TDictionary<string, TUnitModel>;
    FHelpers: TDictionary<TUnitModel, TArray<TSymbol>>;
    // Both are asked for on every name, so they are built once per unit.
    FUsed: TDictionary<TUnitModel, TArray<TUnitModel>>;
    FActiveHelpers: TDictionary<TUnitModel, TDictionary<string, TSymbol>>;
    // State of the walk
    FModel: TUnitModel;
    FLocals: TList<TSymbol>;
    FLocalTypes: TDictionary<TSymbol, TVal>;
    FWiths: TList<TVal>;
    // The number of locals at the time each "with" was entered: its members hide those.
    FWithLocals: TList<Integer>;
    FClass: TSymbol;
    FRoutine: TSymbol;
    FVisit: TOccurrenceProc;
    FByNode: TDictionary<TNode, TSymbol>;
    FDepth: Integer;           // nesting of the walked code
    FArgumentTypes: TArray<TVal>;   // of the call whose routine is being looked up
    FTypeDepth: Integer;       // recursion through type declarations
    FOnUnresolved: TProc<TNode>;
    FOnUnknownMember: TProc<TNode>;
    FOnCall: TCallProc;
    FOnAssign: TAssignProc;
    FOnEvaluated: TEvaluatedProc;
    FUnknownWith: Integer;     // "with" statements around whose value has an unknown type
    FMissBase: TSymbol;        // type of the value whose member is missing
    // Position of a requested context
    FWantLine, FWantCol: Integer;
    FContext: TContext;
    FSnapping: Boolean;
    function ActiveHelpers(AModel: TUnitModel): TDictionary<string, TSymbol>;
    procedure Miss(ANode: TNode);
    // How well the types of the arguments suit a routine; negative: not at all.
    function ArgumentScore(AItem: TSymbol; AArguments: Integer): Integer;
    function NewVal(AKind: TValKind; ASymbol: TSymbol = nil; const AName: string = ''): TVal;
    function UnitModel(const AName: string): TUnitModel;
    function UsedUnits(AModel: TUnitModel): TArray<TUnitModel>;
    function IsUsedUnit(const AName: string): Boolean;
    // Types
    function LookupType(const AName: string; AAt: TSymbol; AArity: Integer): TSymbol;
    function TypeOfRef(ARef: TTypeRef; AAt: TSymbol; ABindings: TDictionary<string, TVal>): TVal;
    function AncestorBindings(AValue: TVal; AAncestor: TSymbol): TDictionary<string, TVal>;
    procedure ConstantValue(ANode: TNode; AType: TVal);
    // "property Items;" takes its type from the property of an ancestor with the same name.
    function Declared(ASymbol: TSymbol): TSymbol;
    function Instance(ASymbol: TSymbol; AOwner: TVal): TVal;
    function Ancestor(AType: TSymbol): TSymbol;
    function HelpersFor(AType: TSymbol; const ABuiltin: string): TArray<TSymbol>;
    function HelpersOf(AModel: TUnitModel): TArray<TSymbol>;
    function FindMember(AValue: TVal; const AName: string; AArguments, AArity: Integer): TSymbol;
    function Pick(AList: TList<TSymbol>; AArguments, AArity: Integer): TSymbol;
    function Find(const AName: string; AArguments, AArity: Integer; out AOwner: TVal): TSymbol;
    // Walking
    procedure Report(ANode: TNode; ASymbol: TSymbol; ADeclaration, ACall: Boolean); overload;
    procedure Report(ALine, ACol, ALen, AFile: Integer; ASymbol: TSymbol; ADeclaration, ACall, AWrite: Boolean); overload;
    function Declare(AKind: TSymbolKind; ANode: TNode; AType: TVal; const ASignature: string): TSymbol;
    procedure PopLocals(AMark: Integer);
    procedure Declarations(ANode: TNode);
    procedure Declaration(ANode: TNode);
    procedure TypeTree(ANode: TNode);
    procedure ParameterNames(ANode: TNode);
    procedure Attribute(ANode: TNode);
    procedure Attributes(ANode: TNode);
    procedure TypeName(ANode: TNode);
    procedure Routine(ANode: TNode);
    procedure Body(ANode: TNode);
    procedure Statements(ANode: TNode);
    procedure Statement(ANode: TNode);
    function Eval(ANode: TNode; AArguments: Integer = -1): TVal;
    function EvalNode(ANode: TNode; AArguments: Integer): TVal;
    function EvalName(ANode: TNode; AArguments, AArity: Integer): TVal;
    function EvalMember(ANode: TNode; AArguments, AArity: Integer): TVal;
    function Use(ANode: TNode; ASymbol: TSymbol; AOwner: TVal; AArguments: Integer): TVal;
    function ElementOfLoop(ACollection: TVal): TVal;
    // Contexts
    function Contains(ANode: TNode): Boolean;
    function StartsBefore(ANode: TNode): Boolean;
    procedure Snapshot;
    procedure Prepare(AModel: TUnitModel);
    procedure Run;
  public
    // The type of a declaration, or what it stands for in an expression.
    function TypeOfSymbol(ASymbol: TSymbol; AOwner: TVal): TVal;
    constructor Create(AWorkspace: TWorkspace);
    destructor Destroy; override;
    // Reports every name of the unit with the declaration it stands for.
    procedure Walk(AModel: TUnitModel; const AVisit: TOccurrenceProc);
    // The model must still have its tree.
    function ContextAt(AModel: TUnitModel; ALine, ACol: Integer): TContext;
    // The type of an expression in a context. Nil if it is unknown.
    function TypeOfExpression(const AContext: TContext; AExpression: TNode): TVal;
    // The declaration the last name of an expression stands for, nil if unknown.
    function SymbolOfExpression(const AContext: TContext; AExpression: TNode): TSymbol;
    // All declarations of the same name beside this one, itself included.
    function Overloads(ASymbol: TSymbol): TArray<TSymbol>;
    // All members a value offers, ancestors and helpers included; hidden ones are left out.
    function Members(const AContext: TContext; AValue: TVal): TArray<TSymbol>;
    // Every name usable without qualification at the context.
    function Visible(const AContext: TContext): TArray<TSymbol>;
    // The type a unit knows under a name, nil if unknown.
    function TypeNamed(AModel: TUnitModel; const AName: string): TSymbol;
    // Base types of a type, nearest first.
    function Ancestors(AType: TSymbol): TArray<TSymbol>;
    // Text that identifies the declaration of a symbol across parses.
    class function KeyOf(ASymbol: TSymbol): string; static;
    property Workspace: TWorkspace read FWorkspace;
    // A name the compiler knows without a declaration in any source.
    class function IsIntrinsic(const AName: string): Boolean; static;
    // Called for every name of a walk that has no declaration and is no intrinsic.
    property OnUnresolved: TProc<TNode> read FOnUnresolved write FOnUnresolved;
    // Called for a member of a built-in type that nothing declares; only a helper could.
    property OnUnknownMember: TProc<TNode> read FOnUnknownMember write FOnUnknownMember;
    // Called for every call of a routine with the number of its arguments.
    property OnCall: TCallProc read FOnCall write FOnCall;
    // Called for every assignment with the types of both sides, which can be nil.
    property OnAssign: TAssignProc read FOnAssign write FOnAssign;
    // Called for every expression with its type, which can be nil; the types live as long as the resolver.
    property OnEvaluated: TEvaluatedProc read FOnEvaluated write FOnEvaluated;
    // Inside OnUnresolved: whether everything that could declare the name is known.
    function MissIsCertain: Boolean;
    // Whether the type and all its ancestors are known.
    function IsComplete(AType: TSymbol): Boolean;
  end;

implementation

uses
  System.StrUtils;

const
  MaxWalkDepth = 600;

  BuiltinTypes: array[0..45] of string = ('integer', 'string', 'boolean', 'byte', 'word', 'cardinal', 'int64', 'uint64',
    'char', 'ansichar', 'widechar', 'double', 'single', 'extended', 'currency', 'pointer', 'variant', 'olevariant',
    'nativeint', 'nativeuint', 'longint', 'longword', 'shortint', 'smallint', 'ansistring', 'unicodestring',
    'rawbytestring', 'utf8string', 'widestring', 'shortstring', 'real', 'comp', 'pchar', 'pwidechar', 'pansichar',
    'text', 'textfile', 'file', 'bytebool', 'wordbool', 'longbool', 'uint32', 'int32', 'sizeint', 'sizeuint',
    'ucs4char');
  IntegerRoutines: array[0..6] of string = ('length', 'ord', 'high', 'low', 'sizeof', 'pos', 'trunc');
  ArgumentRoutines: array[0..6] of string = ('copy', 'pred', 'succ', 'abs', 'sqr', 'default', 'concat');
  OtherRoutines: array[0..95] of string = ('gettypekind', 'ismanagedtype', 'isconstvalue', 'hasweakref',
    'isdestroyingcontext', 'openstring', 'sealed', 'inc', 'dec', 'exit', 'break', 'continue', 'write', 'writeln', 'read',
    'readln', 'new', 'dispose', 'setlength', 'include', 'exclude', 'fillchar', 'move', 'str', 'val', 'insert',
    'delete', 'assigned', 'typeinfo', 'halt', 'nameof', 'round', 'chr', 'atomicincrement', 'atomicdecrement',
    'atomicexchange', 'atomiccmpexchange', 'getmem', 'freemem', 'reallocmem', 'addr', 'slice', 'maxint', 'maxlongint', 'odd', 'setstring', 'eof', 'pi',
    'assert', 'writestr', 'readstr', 'initialize', 'finalize', 'getdir', 'varclear', 'varcast', 'varcopy',
    'returnaddress', 'sysinit', 'addressofreturnaddress',
    'assignfile', 'closefile', 'rewrite', 'reset', 'append', 'flush', 'seek', 'seekeof',
    'seekeoln', 'eoln', 'filepos', 'filesize', 'blockread', 'blockwrite', 'truncate', 'erase',
    'rename', 'ioresult', 'chdir', 'mkdir', 'rmdir', 'settextbuf', 'random', 'randomize',
    'upcase', 'lo', 'hi', 'swap', 'int', 'frac', 'vararrayredim', 'vararraycreate',
    'vararrayof', 'varisclear', 'close', 'assign');

  ExpressionKinds = [nkIdentifier, nkNumber, nkString, nkNil, nkBinary, nkUnary, nkMember, nkCall, nkIndex, nkDeref,
    nkAddressOf, nkSet, nkRange, nkAnonymousMethod, nkInherited, nkConditional, nkGeneric, nkFormatArg, nkNamedArg,
    nkAggregate, nkFieldValue, nkParen];
  TypeKinds = [nkTypeName, nkStringType, nkArrayType, nkOpenArrayOfConst, nkSetType, nkPointerType, nkFileType,
    nkClassOfType, nkProcType, nkSubrangeType, nkClassType, nkRecordType, nkInterfaceType, nkDispinterfaceType,
    nkObjectType, nkHelperType, nkEnumType];

{ TVal }

destructor TVal.Destroy;
begin
  Bindings.Free;
  inherited;
end;

function TVal.Text: string;
var
  Value: TVal;
  Parameter: string;
begin
  case Kind of
    vtInstance, vtMeta:
      begin
        if Symbol = nil then
          Exit('');
        Result := Symbol.QualifiedName;
        if Result = '' then
          Result := KindNames[Symbol.Kind];
        if (Symbol.GenericParams <> nil) and (Bindings <> nil) then
        begin
          Result := Result + '<';
          for Parameter in Symbol.GenericParams do
          begin
            if not Result.EndsWith('<') then
              Result := Result + ', ';
            if Bindings.TryGetValue(LowerCase(Parameter), Value) and (Value <> nil) then
              Result := Result + Value.Text
            else
              Result := Result + Parameter;
          end;
          Result := Result + '>';
        end;
        if Kind = vtMeta then
          Result := 'class of ' + Result;
      end;
    vtArray:
      if Element = nil then
        Result := 'array'
      else
        Result := 'array of ' + Element.Text;
    vtPointer:
      if Element = nil then
        Result := 'Pointer'
      else
        Result := '^' + Element.Text;
    vtSet:
      if Element = nil then
        Result := 'set'
      else
        Result := 'set of ' + Element.Text;
    vtProc:
      Result := 'procedural';
    vtClassOf:
      if Element = nil then
        Result := 'class of'
      else
        Result := 'class of ' + Element.Text;
    vtBuiltin, vtUnit:
      Result := Name;
  else
    Result := '';
  end;
end;

{ TResolver }

constructor TResolver.Create(AWorkspace: TWorkspace);
begin
  inherited Create;
  FWorkspace := AWorkspace;
  FVals := TObjectList<TVal>.Create(True);
  FPool := TObjectList<TSymbol>.Create(True);
  FPoolRefs := TObjectList<TTypeRef>.Create(True);
  FUnits := TDictionary<string, TUnitModel>.Create;
  FHelpers := TDictionary<TUnitModel, TArray<TSymbol>>.Create;
  FUsed := TDictionary<TUnitModel, TArray<TUnitModel>>.Create;
  FActiveHelpers := TObjectDictionary<TUnitModel, TDictionary<string, TSymbol>>.Create([doOwnsValues]);
  FLocals := TList<TSymbol>.Create;
  FLocalTypes := TDictionary<TSymbol, TVal>.Create;
  FWiths := TList<TVal>.Create;
  FWithLocals := TList<Integer>.Create;
  FByNode := TDictionary<TNode, TSymbol>.Create;
end;

destructor TResolver.Destroy;
begin
  FByNode.Free;
  FWiths.Free;
  FWithLocals.Free;
  FLocalTypes.Free;
  FLocals.Free;
  FActiveHelpers.Free;
  FUsed.Free;
  FHelpers.Free;
  FUnits.Free;
  FPoolRefs.Free;
  FPool.Free;
  FVals.Free;
  inherited;
end;

class function TResolver.KeyOf(ASymbol: TSymbol): string;
begin
  if ASymbol.Kind = skUnit then
    Result := LowerCase(ASymbol.Owner.FileName)
  else
    Result := Format('%s:%d:%d', [LowerCase(ASymbol.Owner.FileOf(ASymbol.FileIndex)), ASymbol.Line, ASymbol.Col]);
end;

function TResolver.NewVal(AKind: TValKind; ASymbol: TSymbol; const AName: string): TVal;
begin
  Result := TVal.Create;
  FVals.Add(Result);
  Result.Kind := AKind;
  Result.Symbol := ASymbol;
  Result.Name := AName;
end;

function TResolver.UnitModel(const AName: string): TUnitModel;
var
  Key: string;
begin
  Key := LowerCase(AName);
  if not FUnits.TryGetValue(Key, Result) then
  begin
    Result := FWorkspace.ModelOfUnit(AName);
    FUnits.Add(Key, Result);
  end;
end;

// The used units in the order of the search: last one first, then System.
function TResolver.UsedUnits(AModel: TUnitModel): TArray<TUnitModel>;
var
  List: TList<TUnitModel>;

  procedure Add(const AName: string);
  var
    Found: TUnitModel;
  begin
    Found := UnitModel(AName);
    if (Found <> nil) and (Found <> AModel) and not List.Contains(Found) then
      List.Add(Found);
  end;

var
  I: Integer;
begin
  if FUsed.TryGetValue(AModel, Result) then
    Exit;
  List := TList<TUnitModel>.Create;
  try
    for I := High(AModel.UsesImplementation) downto 0 do
      Add(AModel.UsesImplementation[I]);
    for I := High(AModel.UsesInterface) downto 0 do
      Add(AModel.UsesInterface[I]);
    if AModel.IsFpc then
    begin
      Add('objpas');
      Add('system');
    end
    else
    begin
      Add('SysInit');
      Add('System');
    end;
    Result := List.ToArray;
    FUsed.Add(AModel, Result);
  finally
    List.Free;
  end;
end;

function TResolver.IsUsedUnit(const AName: string): Boolean;

  function Matches(const AList: TArray<string>): Boolean;
  var
    Item: string;
  begin
    for Item in AList do
    begin
      if SameText(Item, AName) then
        Exit(True);
      // With unit scope names "SysUtils.Format" means "System.SysUtils".
      for var Space in FWorkspace.Settings.Namespaces do
        if SameText(Item, Space + '.' + AName) then
          Exit(True);
    end;
    Result := False;
  end;

begin
  Result := Matches(FModel.UsesInterface) or Matches(FModel.UsesImplementation) or SameText(AName, 'System') or
    SameText(AName, FModel.Name);
end;

{ Types }

function Arity(ASymbol: TSymbol): Integer;
begin
  Result := Length(ASymbol.GenericParams);
end;

// A type of that name as seen from the declaration AAt.
function TResolver.LookupType(const AName: string; AAt: TSymbol; AArity: Integer): TSymbol;
var
  Parts: TArray<string>;
  Model, Used: TUnitModel;
  I, Count: Integer;
  Exact: Boolean;

  function Choose(AList: TList<TSymbol>): TSymbol;
  var
    Item: TSymbol;
  begin
    Result := nil;
    if AList = nil then
      Exit;
    for Item in AList do
      if Item.IsType then
      begin
        if (AArity < 0) or (Arity(Item) = AArity) then
          Exit(Item);
        if (Result = nil) and not Exact then
          Result := Item;
      end;
  end;

  function InScopes(const AName: string): TSymbol;
  var
    Scope: TSymbol;
    Unit_: TUnitModel;
    Depth: Integer;
  begin
    // Type parameters and nested types of the surrounding declarations and their ancestors.
    Scope := AAt;
    while (Scope <> nil) and (Scope.Kind <> skUnit) do
    begin
      var Current := Scope;
      Depth := 0;
      while (Current <> nil) and (Depth < 40) do
      begin
        Result := Choose(Current.MembersNamed(AName));
        if Result <> nil then
          Exit;
        if (Current.Kind in [skClass, skInterface]) and (Current.Ancestors <> nil) and (Current <> AAt) then
          Current := Ancestor(Current)
        else
          Current := nil;
        Inc(Depth);
      end;
      Scope := Scope.Parent;
    end;
    Result := Choose(Model.Implementation_.Named(AName));
    if Result <> nil then
      Exit;
    Result := Choose(Model.Interface_.Named(AName));
    if Result <> nil then
      Exit;
    for Unit_ in UsedUnits(Model) do
    begin
      Result := Choose(Unit_.Interface_.Named(AName));
      if Result <> nil then
        Exit;
    end;
  end;

begin
  Result := nil;
  Exact := False;
  if (AName = '') or (FTypeDepth > 40) then
    Exit;
  if AAt <> nil then
    Model := AAt.Owner
  else
    Model := FModel;
  Parts := AName.Split(['.']);
  Count := Length(Parts);
  Inc(FTypeDepth);
  try
    // "System.SysUtils.TEncoding": the longest prefix that names a unit.
    for I := Count - 1 downto 1 do
    begin
      var Prefix := string.Join('.', Parts, 0, I);
      if Pos('<', Prefix) > 0 then
        Continue;
      Used := UnitModel(Prefix);
      if Used <> nil then
      begin
        Result := Choose(Used.Interface_.Named(Parts[I]));
        for var J := I + 1 to Count - 1 do
          if Result <> nil then
            Result := Choose(Result.MembersNamed(Parts[J]));
        if Result <> nil then
          Exit;
      end;
    end;
    var First := Parts[0];
    if Pos('<', First) > 0 then
      First := Copy(First, 1, Pos('<', First) - 1);
    // The number of type parameters decides first: "TArray<T>" is not the class "TArray".
    Exact := AArity >= 0;
    Result := InScopes(First);
    if (Result = nil) and Exact then
    begin
      Exact := False;
      Result := InScopes(First);
    end;
    Exact := False;
    for I := 1 to Count - 1 do
      if Result <> nil then
        Result := Choose(Result.MembersNamed(Parts[I]));
  finally
    Dec(FTypeDepth);
  end;
end;

function TResolver.TypeOfRef(ARef: TTypeRef; AAt: TSymbol; ABindings: TDictionary<string, TVal>): TVal;
var
  Found: TSymbol;
  Bound: TVal;
  I, Count: Integer;
begin
  Result := nil;
  if (ARef = nil) or (FTypeDepth > 60) then
    Exit;
  Inc(FTypeDepth);
  try
    case ARef.Form of
      tfNamed:
        begin
          if (ABindings <> nil) and ABindings.TryGetValue(LowerCase(ARef.Name), Bound) then
            Exit(Bound);
          Count := 0;
          if ARef.Args <> nil then
            Count := ARef.Args.Count;
          Found := LookupType(ARef.Name, AAt, Count);
          if Found = nil then
          begin
            // "TArray<T>" and "PByte" may be unknown without the library.
            if SameText(ARef.Name, 'TArray') and (Count = 1) then
            begin
              Result := NewVal(vtArray);
              Result.Element := TypeOfRef(ARef.Args[0], AAt, ABindings);
              Exit;
            end;
            Exit(NewVal(vtBuiltin, nil, ARef.Name));
          end;
          Result := Instance(Found, nil);
          // A type nested in a generic one sees the arguments of the outer type.
          if (ARef.Args = nil) and (ABindings <> nil) and (Result <> nil) and (Result.Bindings = nil) and
            (Found.Parent <> nil) and Found.Parent.IsType then
          begin
            var Nested := NewVal(Result.Kind, Result.Symbol, Result.Name);
            Nested.Element := Result.Element;
            Nested.Bindings := TDictionary<string, TVal>.Create(ABindings);
            Result := Nested;
          end;
          if (ARef.Args <> nil) and (Result <> nil) then
          begin
            var Types := TDictionary<string, TVal>.Create;
            for I := 0 to ARef.Args.Count - 1 do
              if I <= High(Found.GenericParams) then
                Types.AddOrSetValue(LowerCase(Found.GenericParams[I]), TypeOfRef(ARef.Args[I], AAt, ABindings));
            // An alias such as TArray<T> = array of T is expanded with the arguments.
            if Found.Kind = skType then
            begin
              Result := TypeOfRef(Found.TypeRef, Found, Types);
              Types.Free;
            end
            else
            begin
              var Copy_ := NewVal(Result.Kind, Result.Symbol, Result.Name);
              Copy_.Bindings := Types;
              Result := Copy_;
            end;
          end;
        end;
      tfArray:
        begin
          Result := NewVal(vtArray);
          Result.Element := TypeOfRef(ARef.Element, AAt, ABindings);
        end;
      tfSet:
        begin
          Result := NewVal(vtSet);
          Result.Element := TypeOfRef(ARef.Element, AAt, ABindings);
        end;
      tfPointer:
        begin
          Result := NewVal(vtPointer);
          Result.Element := TypeOfRef(ARef.Element, AAt, ABindings);
        end;
      tfClassOf:
        begin
          Result := NewVal(vtClassOf);
          Result.Element := TypeOfRef(ARef.Element, AAt, ABindings);
        end;
      tfProc:
        begin
          Result := NewVal(vtProc);
          Result.Element := TypeOfRef(ARef.Element, AAt, ABindings);
        end;
      tfFile:
        Result := NewVal(vtBuiltin, nil, 'file');
      tfInline:
        Result := NewVal(vtInstance, ARef.Inline_);
    else
      Result := NewVal(vtBuiltin, nil, 'Integer');
    end;
  finally
    Dec(FTypeDepth);
  end;
end;

// The value of a type: aliases are followed, structured types stand for themselves.
function TResolver.Instance(ASymbol: TSymbol; AOwner: TVal): TVal;
var
  Bindings: TDictionary<string, TVal>;
begin
  if ASymbol = nil then
    Exit(nil);
  // "TDateTime = type Double" is a type of its own, with its own helpers.
  if (ASymbol.Kind = skType) and (sfStrongAlias in ASymbol.Flags) and (ASymbol.TypeRef <> nil) and
    (ASymbol.TypeRef.Form = tfNamed) then
  begin
    Result := TypeOfRef(ASymbol.TypeRef, ASymbol, nil);
    if (Result <> nil) and (Result.Kind = vtBuiltin) then
      Result := NewVal(vtBuiltin, nil, ASymbol.Name);
    Exit;
  end;
  if ASymbol.Kind = skType then
  begin
    if AOwner = nil then
      Bindings := nil
    else
      Bindings := AOwner.Bindings;
    Result := TypeOfRef(ASymbol.TypeRef, ASymbol, Bindings);
    // A strong alias of a basic type keeps its name, so that helpers for it are found.
    if (Result <> nil) and (Result.Kind = vtBuiltin) and (ASymbol.TypeRef.Form = tfNamed) then
      Result := NewVal(vtBuiltin, nil, Result.Name);
  end
  else
    Result := NewVal(vtInstance, ASymbol);
end;

// The type of a variable, field, property, parameter, constant or of a routine's result.
function TResolver.TypeOfSymbol(ASymbol: TSymbol; AOwner: TVal): TVal;
var
  Bindings, Inherited_: TDictionary<string, TVal>;
begin
  if ASymbol = nil then
    Exit(nil);
  if FLocalTypes.TryGetValue(ASymbol, Result) then
    Exit;
  Bindings := nil;
  Inherited_ := nil;
  if AOwner <> nil then
  begin
    Bindings := AOwner.Bindings;
    // A member of a generic ancestor: its parameters stand for the arguments given in the ancestor list.
    if (AOwner.Symbol <> nil) and (ASymbol.Parent <> nil) and ASymbol.Parent.IsType and
      (ASymbol.Parent <> AOwner.Symbol) then
    begin
      Inherited_ := AncestorBindings(AOwner, ASymbol.Parent);
      if Inherited_ <> nil then
        Bindings := Inherited_;
    end;
  end;
  try
  case ASymbol.Kind of
    skEnumValue:
      Result := NewVal(vtInstance, ASymbol.Parent);
    skClass, skRecord, skInterface, skObject, skHelper, skEnum, skTypeParam:
      Result := NewVal(vtMeta, ASymbol);
    skType:
      begin
        Result := Instance(ASymbol, AOwner);
        if (Result <> nil) and (Result.Kind = vtInstance) then
          Result := NewVal(vtMeta, Result.Symbol);
      end;
    skUnit:
      Result := NewVal(vtUnit, nil, ASymbol.Name);
    skConstructor:
      Result := Instance(ASymbol.Parent, AOwner);
  else
    Result := TypeOfRef(Declared(ASymbol).TypeRef, Declared(ASymbol), Bindings);
  end;
  finally
    Inherited_.Free;
  end;
end;

function TResolver.Declared(ASymbol: TSymbol): TSymbol;
var
  Current: TSymbol;
  List: TList<TSymbol>;
  Depth: Integer;
begin
  Result := ASymbol;
  if (ASymbol.Kind <> skProperty) or (ASymbol.TypeRef <> nil) or (ASymbol.Parent = nil) then
    Exit;
  Current := Ancestor(ASymbol.Parent);
  Depth := 0;
  while (Current <> nil) and (Depth < 64) do
  begin
    List := Current.MembersNamed(ASymbol.Name);
    if (List <> nil) and (List[0].TypeRef <> nil) then
      Exit(List[0]);
    Current := Ancestor(Current);
    Inc(Depth);
  end;
end;

// The generic arguments as seen by an ancestor of the type of a value; nil if there are none.
function TResolver.AncestorBindings(AValue: TVal; AAncestor: TSymbol): TDictionary<string, TVal>;
var
  Current, Next: TSymbol;
  Map, Step: TDictionary<string, TVal>;
  Depth, I: Integer;
begin
  Result := nil;
  Current := AValue.Symbol;
  Map := AValue.Bindings;
  Depth := 0;
  while (Current <> nil) and (Current <> AAncestor) and (Depth < 40) do
  begin
    Next := Ancestor(Current);
    if Next = nil then
      Break;
    if (Current.Ancestors <> nil) and (Current.Ancestors.Count > 0) and (Current.Ancestors[0].Args <> nil) and
      (Next.GenericParams <> nil) then
    begin
      if Map = nil then
        Step := TDictionary<string, TVal>.Create
      else
        Step := TDictionary<string, TVal>.Create(Map);
      for I := 0 to Current.Ancestors[0].Args.Count - 1 do
        if I <= High(Next.GenericParams) then
          Step.AddOrSetValue(LowerCase(Next.GenericParams[I]),
            TypeOfRef(Current.Ancestors[0].Args[I], Current, Map));
      Result.Free;
      Result := Step;
      Map := Step;
    end;
    Current := Next;
    Inc(Depth);
  end;
end;

function TResolver.Ancestor(AType: TSymbol): TSymbol;
var
  Ref: TTypeRef;
begin
  Result := nil;
  if (AType = nil) or (FTypeDepth > 40) then
    Exit;
  Ref := nil;
  if (AType.Ancestors <> nil) and (AType.Ancestors.Count > 0) then
    Ref := AType.Ancestors[0];
  Inc(FTypeDepth);
  try
    if Ref <> nil then
    begin
      var Count := 0;
      if Ref.Args <> nil then
        Count := Ref.Args.Count;
      // Ancestors are looked up from outside the type: its own nested types are not yet known there.
      Result := LookupType(Ref.Name, AType.Parent, Count);
      if (Result = nil) or (Result = AType) then
        Result := LookupType(Ref.Name, AType.Owner.UnitSymbol, Count);
      // "TStringArray = TList<string>" as ancestor.
      while (Result <> nil) and (Result.Kind = skType) and (Result.TypeRef <> nil) and (Result.TypeRef.Form = tfNamed) do
      begin
        var Alias := Result;
        Result := LookupType(Alias.TypeRef.Name, Alias, -1);
        if Result = Alias then
          Result := nil;
      end;
      // "TEncoding = class(TEncoding)" refers to the one of another unit.
      if Result = AType then
      begin
        Result := nil;
        for var Used in UsedUnits(AType.Owner) do
          if Result = nil then
            Result := Used.Interface_.Find(Ref.Name);
      end;
    end
    else if (AType.Kind = skClass) and not SameText(AType.Name, 'TObject') then
      Result := LookupType('System.TObject', AType, 0)
    else if (AType.Kind = skInterface) and not SameText(AType.Name, 'IInterface') then
      Result := LookupType('System.IInterface', AType, 0);
  finally
    Dec(FTypeDepth);
  end;
end;

function TResolver.TypeNamed(AModel: TUnitModel; const AName: string): TSymbol;
var
  Context: TContext;
begin
  Context := Default(TContext);
  Context.Model := AModel;
  TypeOfExpression(Context, nil);
  Result := LookupType(AName, AModel.UnitSymbol, -1);
end;

function TResolver.Ancestors(AType: TSymbol): TArray<TSymbol>;
var
  Item: TSymbol;
  List: TList<TSymbol>;
begin
  List := TList<TSymbol>.Create;
  try
    Item := Ancestor(AType);
    while (Item <> nil) and (Item <> AType) and not List.Contains(Item) and (List.Count < 64) do
    begin
      List.Add(Item);
      Item := Ancestor(Item);
    end;
    Result := List.ToArray;
  finally
    List.Free;
  end;
end;

function TResolver.HelpersOf(AModel: TUnitModel): TArray<TSymbol>;
var
  Item: TSymbol;
begin
  if not FHelpers.TryGetValue(AModel, Result) then
  begin
    Result := nil;
    for Item in AModel.Symbols do
      if Item.Kind = skHelper then
        Result := Result + [Item];
    FHelpers.Add(AModel, Result);
  end;
end;

function NormalizedType(const AName: string): string;
begin
  Result := LowerCase(AName);
  Result := Result.Substring(Result.LastIndexOf('.') + 1);
  if (Result = 'unicodestring') then
    Result := 'string'
  else if (Result = 'int32') or (Result = 'longint') then
    Result := 'integer'
  else if (Result = 'uint32') or (Result = 'longword') then
    Result := 'cardinal'
  else if Result = 'real' then
    Result := 'double';
end;

// The helper that counts for each type in a unit: its own first, then the used units in the order of the search.
function TResolver.ActiveHelpers(AModel: TUnitModel): TDictionary<string, TSymbol>;
var
  Map: TDictionary<string, TSymbol>;

  procedure Take(ASource: TUnitModel);
  var
    Own: TDictionary<string, TSymbol>;
    Item: TSymbol;
    Key: string;
  begin
    // Within one unit the last helper for a type hides the earlier ones.
    Own := TDictionary<string, TSymbol>.Create;
    try
      for Item in HelpersOf(ASource) do
        if (Item.HelperFor <> nil) and ((ASource = AModel) or (sfInterface in Item.Flags)) then
          Own.AddOrSetValue(NormalizedType(Item.HelperFor.Name), Item);
      for Key in Own.Keys do
        if not Map.ContainsKey(Key) then
          Map.Add(Key, Own[Key]);
    finally
      Own.Free;
    end;
  end;

var
  Used: TUnitModel;
begin
  if FActiveHelpers.TryGetValue(AModel, Result) then
    Exit;
  Map := TDictionary<string, TSymbol>.Create;
  // Stored first: looking up the used units may ask again.
  FActiveHelpers.Add(AModel, Map);
  Take(AModel);
  for Used in UsedUnits(AModel) do
    Take(Used);
  Result := Map;
end;

// The helper that is active for a type: the one of the nearest scope. At most one is returned.
function TResolver.HelpersFor(AType: TSymbol; const ABuiltin: string): TArray<TSymbol>;
var
  Wanted: string;
  Found: TSymbol;
begin
  Result := nil;
  if AType <> nil then
    Wanted := NormalizedType(AType.Name)
  else
    Wanted := NormalizedType(ABuiltin);
  if (Wanted <> '') and ActiveHelpers(FModel).TryGetValue(Wanted, Found) then
    Result := [Found];
end;

// Among overloads the first whose parameter count fits.
function TResolver.Pick(AList: TList<TSymbol>; AArguments, AArity: Integer): TSymbol;
var
  Item: TSymbol;
begin
  Result := nil;
  if AList = nil then
    Exit;
  if AArity >= 0 then
    for Item in AList do
      if Arity(Item) = AArity then
        Exit(Item);
  if AArguments >= 0 then
  begin
    var Best := Low(Integer);
    for Item in AList do
      if Item.IsRoutine and (AArguments <= Item.ParamCount) and (AArguments >= Item.RequiredParamCount) then
      begin
        if AList.Count = 1 then
          Exit(Item);
        var Score := ArgumentScore(Item, AArguments);
        if Score > Best then
        begin
          Best := Score;
          Result := Item;
        end;
      end;
    if Result <> nil then
      Exit;
  end;
  // A name used without arguments means the form without required parameters.
  for Item in AList do
    if not Item.IsRoutine or (Item.RequiredParamCount = 0) then
      Exit(Item);
  Result := AList[0];
end;

function TResolver.ArgumentScore(AItem: TSymbol; AArguments: Integer): Integer;

  function Family(const AName: string): Integer;
  begin
    if MatchText(AName, ['Integer', 'Cardinal', 'Byte', 'Word', 'ShortInt', 'SmallInt', 'Int64', 'UInt64', 'NativeInt',
      'NativeUInt', 'LongInt', 'LongWord', 'FixedInt', 'FixedUInt']) then
      Result := 1
    else if MatchText(AName, ['Double', 'Single', 'Extended', 'Currency', 'Real', 'Comp', 'TDateTime', 'TDate', 'TTime']) then
      Result := 2
    else if MatchText(AName, ['string', 'UnicodeString', 'AnsiString', 'WideString', 'RawByteString', 'UTF8String',
      'ShortString']) then
      Result := 3
    else if MatchText(AName, ['Char', 'AnsiChar', 'WideChar']) then
      Result := 4
    else if SameText(AName, 'Boolean') then
      Result := 5
    else
      Result := 0;
  end;

var
  Member, Current: TSymbol;
  Index, Depth, Wanted, Given: Integer;
  Value, Argument: TVal;
begin
  Result := 0;
  if (AItem.Members = nil) or (Length(FArgumentTypes) <> AArguments) then
    Exit;
  Index := 0;
  for Member in AItem.Members do
  begin
    if Member.Kind <> skParam then
      Continue;
    if Index > High(FArgumentTypes) then
      Break;
    Argument := FArgumentTypes[Index];
    Inc(Index);
    Value := TypeOfRef(Member.TypeRef, Member, nil);
    if (Value = nil) or (Argument = nil) then
      Continue;
    if (Value.Kind = vtBuiltin) and (Argument.Kind = vtBuiltin) then
    begin
      Wanted := Family(Value.Name);
      Given := Family(Argument.Name);
      if SameText(Value.Name, Argument.Name) then
        Inc(Result, 4)
      else if (Wanted = 0) or (Given = 0) then
        Continue
      else if Wanted = Given then
        Inc(Result, 3)
      else if (Given = 1) and (Wanted = 2) or (Given = 4) and (Wanted = 3) then
        Inc(Result, 1)
      else
        Dec(Result, 100);
    end
    else if (Value.Kind = vtInstance) and (Argument.Kind = vtInstance) then
    begin
      Current := Argument.Symbol;
      Depth := 0;
      while (Current <> nil) and (Current <> Value.Symbol) and (Depth < 40) do
      begin
        Current := Ancestor(Current);
        Inc(Depth);
      end;
      if Current <> nil then
        Inc(Result, IfThen(Depth = 0, 4, 2));
    end
    // A class against a plain value, or the other way round.
    else if (Value.Kind = vtBuiltin) and (Family(Value.Name) > 0) and (Argument.Kind = vtInstance) or
      (Argument.Kind = vtBuiltin) and (Family(Argument.Name) > 0) and (Value.Kind = vtInstance) and
      (Value.Symbol <> nil) and (Value.Symbol.Kind = skClass) then
      Dec(Result, 100);
  end;
end;

function TResolver.FindMember(AValue: TVal; const AName: string; AArguments, AArity: Integer): TSymbol;
var
  Current: TSymbol;
  Helper: TSymbol;
  Depth: Integer;
  List: TList<TSymbol>;
  Fallback: TSymbol;
begin
  Result := nil;
  Fallback := nil;
  if AValue = nil then
    Exit;
  case AValue.Kind of
    vtUnit:
      begin
        var Model := UnitModel(AValue.Name);
        if Model <> nil then
        begin
          Result := Pick(Model.Interface_.Named(AName), AArguments, AArity);
          if (Result = nil) and (Model = FModel) then
            Result := Pick(Model.Implementation_.Named(AName), AArguments, AArity);
        end;
      end;
    vtPointer:
      // "P.Field" dereferences.
      Result := FindMember(AValue.Element, AName, AArguments, AArity);
    vtClassOf:
      if (AValue.Element <> nil) and (AValue.Element.Kind = vtInstance) then
        Result := FindMember(NewVal(vtMeta, AValue.Element.Symbol), AName, AArguments, AArity);
    vtBuiltin, vtArray, vtSet:
      begin
        if AValue.Kind = vtBuiltin then
          for Helper in HelpersFor(nil, AValue.Name) do
            Result := Pick(Helper.MembersNamed(AName), AArguments, AArity);
      end;
    vtInstance, vtMeta:
      begin
        Current := AValue.Symbol;
        Depth := 0;
        while (Current <> nil) and (Depth < 64) do
        begin
          for Helper in HelpersFor(Current, '') do
          begin
            var Helped := Pick(Helper.MembersNamed(AName), AArguments, AArity);
            // Helpers may inherit from helpers.
            if (Helped = nil) and (Helper.Ancestors <> nil) then
            begin
              var Base := LookupType(Helper.Ancestors[0].Name, Helper, -1);
              if Base <> nil then
                Helped := Pick(Base.MembersNamed(AName), AArguments, AArity);
            end;
            if Helped <> nil then
              Exit(Helped);
          end;
          List := Current.MembersNamed(AName);
          if List <> nil then
          begin
            Result := Pick(List, AArguments, AArity);
            if (Result <> nil) and Result.IsRoutine and (AArguments >= 0) and (ArgumentScore(Result, AArguments) < 0) then
            begin
              // An ancestor may declare the form for these types.
              if Fallback = nil then
                Fallback := Result;
              Result := nil;
              Current := Ancestor(Current);
              Inc(Depth);
              Continue;
            end;
            // Overloads of the ancestors are reachable if no own one fits.
            if (Result = nil) or not (Result.IsRoutine and (sfOverload in Result.Flags) and (AArguments >= 0) and
              ((AArguments > Result.ParamCount) or (AArguments < Result.RequiredParamCount))) then
              Exit;
          end;
          if Current.Kind = skTypeParam then
          begin
            if Current.Constraint <> nil then
              Current := LookupType(Current.Constraint.Name, Current, -1)
            else
              Current := LookupType('System.TObject', Current, 0);
          end
          else if Current.Kind in [skClass, skInterface, skObject] then
            Current := Ancestor(Current)
          else
            Current := nil;
          Inc(Depth);
        end;
        if Result = nil then
          Result := Fallback;
      end;
  end;
end;

// An unqualified name at the current position of the walk.
function TResolver.Find(const AName: string; AArguments, AArity: Integer; out AOwner: TVal): TSymbol;
var
  I: Integer;
  Scope: TSymbol;
  Used: TUnitModel;
begin
  AOwner := nil;
  // Names declared inside a "with" statement come before its members, and these before the names declared outside.
  var Local := FLocals.Count - 1;
  for I := FWiths.Count - 1 downto 0 do
  begin
    while Local >= FWithLocals[I] do
    begin
      if SameText(FLocals[Local].Name, AName) then
        Exit(FLocals[Local]);
      Dec(Local);
    end;
    Result := FindMember(FWiths[I], AName, AArguments, AArity);
    if Result <> nil then
    begin
      AOwner := FWiths[I];
      Exit;
    end;
  end;
  for I := Local downto 0 do
    if SameText(FLocals[I].Name, AName) then
      Exit(FLocals[I]);
  Scope := FClass;
  while (Scope <> nil) and (Scope.Kind <> skUnit) do
  begin
    var Value := NewVal(vtInstance, Scope);
    Result := FindMember(Value, AName, AArguments, AArity);
    if Result <> nil then
    begin
      AOwner := Value;
      Exit;
    end;
    Scope := Scope.Parent;
  end;
  if (FClass <> nil) and (FClass.Kind = skHelper) then
  begin
    var Helped := TypeOfRef(FClass.HelperFor, FClass, nil);
    Result := FindMember(Helped, AName, AArguments, AArity);
    if Result <> nil then
    begin
      AOwner := Helped;
      Exit;
    end;
  end;
  Result := Pick(FModel.Implementation_.Named(AName), AArguments, AArity);
  if Result <> nil then
    Exit;
  Result := Pick(FModel.Interface_.Named(AName), AArguments, AArity);
  if Result <> nil then
    Exit;
  for Used in UsedUnits(FModel) do
  begin
    Result := Pick(Used.Interface_.Named(AName), AArguments, AArity);
    if Result <> nil then
      Exit;
  end;
  if IsUsedUnit(AName) then
  begin
    Used := UnitModel(AName);
    if Used <> nil then
      Result := Used.UnitSymbol;
  end;
end;

{ Walking }

class function TResolver.IsIntrinsic(const AName: string): Boolean;
begin
  Result := MatchText(AName, IntegerRoutines) or MatchText(AName, ArgumentRoutines) or
    MatchText(AName, OtherRoutines) or MatchText(AName, BuiltinTypes) or MatchText(AName, ['True', 'False']);
end;

function TResolver.IsComplete(AType: TSymbol): Boolean;
begin
  for var Step := 0 to 50 do
  begin
    if AType = nil then
      Break;
    case AType.Kind of
      skClass:
        if SameText(AType.Name, 'TObject') then
          Exit(True);
      skInterface:
        // Members of dispatch interfaces are looked up at run time.
        if SameText(AType.Name, 'IDispatch') then
          Break
        else if SameText(AType.Name, 'IInterface') then
          Exit(True);
      skRecord, skEnum:
        Exit(True);
      skObject:
        if (AType.Ancestors = nil) or (AType.Ancestors.Count = 0) then
          Exit(True);
    else
      Break;
    end;
    AType := Ancestor(AType);
  end;
  Result := False;
end;

function TResolver.MissIsCertain: Boolean;
begin
  if FUnknownWith > 0 then
    Exit(False);
  // Variant parts and unions of records are not all recorded as members.
  if FMissBase <> nil then
    Exit((FMissBase.Kind in [skClass, skInterface]) and IsComplete(FMissBase));
  var Scope := FClass;
  while (Scope <> nil) and (Scope.Kind <> skUnit) do
  begin
    // "TFoo" beside "TFoo<T>": an implementation may be linked to the other one.
    for var Part in [FModel.Interface_, FModel.Implementation_] do
    begin
      var Same := Part.Named(Scope.Name);
      if (Same <> nil) and (Same.Count > 1) then
        Exit(False);
    end;
    if not IsComplete(Scope) then
      Exit(False);
    Scope := Scope.Parent;
  end;
  Result := True;
end;

procedure TResolver.Miss(ANode: TNode);
begin
  if Assigned(FOnUnresolved) and Assigned(FVisit) and not IsIntrinsic(ANode.Name) then
    FOnUnresolved(ANode);
end;

procedure TResolver.Report(ALine, ACol, ALen, AFile: Integer; ASymbol: TSymbol; ADeclaration, ACall, AWrite: Boolean);
var
  Item: TOccurrence;
begin
  if not Assigned(FVisit) or (ASymbol = nil) or (ALine <= 0) then
    Exit;
  Item.Line := ALine;
  Item.Col := ACol;
  Item.Len := ALen;
  Item.FileIndex := AFile;
  Item.Symbol := ASymbol;
  if FRoutine <> nil then
    Item.Container := FRoutine
  else
    Item.Container := FModel.UnitSymbol;
  Item.IsDeclaration := ADeclaration;
  Item.IsCall := ACall;
  Item.IsWrite := AWrite;
  FVisit(Item);
end;

procedure TResolver.Report(ANode: TNode; ASymbol: TSymbol; ADeclaration, ACall: Boolean);
var
  Name: string;
  Offset: Integer;
begin
  if ASymbol = nil then
    Exit;
  Name := ANode.Name;
  Offset := 0;
  // Of "System.SysUtils.TEncoding" the last part stands for the symbol.
  if Pos('.', Name) > 0 then
  begin
    Offset := Name.LastIndexOf('.') + 1;
    // The position of a method heading is already that of its last part.
    if ANode.Kind = nkRoutine then
    begin
      Name := Name.Substring(Offset);
      Offset := 0;
    end
    else
    begin
      var Prefix := Name.Substring(0, Offset - 1);
      if IsUsedUnit(Prefix) then
      begin
        var Used := UnitModel(Prefix);
        if Used <> nil then
          Report(ANode.Line, ANode.Col, Length(Prefix), ANode.FileIndex, Used.UnitSymbol, False, False, False);
      end;
      Name := Name.Substring(Offset);
    end;
  end;
  Report(ANode.Line, ANode.Col + Offset, Length(Name), ANode.FileIndex, ASymbol, ADeclaration, ACall, False);
end;

function TResolver.Declare(AKind: TSymbolKind; ANode: TNode; AType: TVal; const ASignature: string): TSymbol;
begin
  Result := TSymbol.Create;
  FPool.Add(Result);
  Result.Kind := AKind;
  Result.Name := ANode.Name;
  Result.Owner := FModel;
  Result.Parent := FRoutine;
  Result.Line := ANode.Line;
  Result.Col := ANode.Col;
  Result.FileIndex := ANode.FileIndex;
  Result.StartLine := ANode.StartLine;
  Result.EndLine := ANode.EndLine;
  Result.Signature := ASignature;
  // The type as written, where the declaration names one.
  if ANode.Kind in [nkVarDecl, nkParam, nkConstDecl] then
    for var I := 0 to ANode.Count - 1 do
      if ANode[I].Kind in [nkTypeName, nkStringType] then
      begin
        Result.TypeRef := FModel.RefOfNode(ANode[I], FRoutine);
        Break;
      end;
  if Result.Signature = '' then
  begin
    Result.Signature := ANode.Name;
    if (AType <> nil) and (AType.Text <> '') then
      Result.Signature := Result.Signature + ': ' + AType.Text;
  end;
  if AType <> nil then
    FLocalTypes.AddOrSetValue(Result, AType);
  FLocals.Add(Result);
  Report(ANode, Result, True, False);
end;

procedure TResolver.PopLocals(AMark: Integer);
begin
  while FLocals.Count > AMark do
    FLocals.Delete(FLocals.Count - 1);
end;

procedure TResolver.TypeName(ANode: TNode);
var
  Found: TSymbol;
  I: Integer;
begin
  var Name := ANode.Name;
  if Pos('<', Name) = 0 then
  begin
    Found := nil;
    // A local type of the routine.
    for I := FLocals.Count - 1 downto 0 do
      if FLocals[I].IsType and SameText(FLocals[I].Name, Name) then
      begin
        Found := FLocals[I];
        Break;
      end;
    if Found = nil then
    begin
      var At := FClass;
      if At = nil then
        At := FModel.UnitSymbol;
      Found := LookupType(Name, At, ANode.Count);
    end;
    if Found = nil then
      Miss(ANode);
    Report(ANode, Found, False, False);
  end;
  for I := 0 to ANode.Count - 1 do
    TypeTree(ANode[I]);
end;

// "[Test]" names the class TestAttribute, "[Ref]" and "[Weak]" are words of the compiler.
procedure TResolver.Attribute(ANode: TNode);
var
  At, Found: TSymbol;
begin
  if (ANode.Name = '') or (Pos(':', ANode.Name) > 0) then
    Exit;
  At := FClass;
  if At = nil then
    At := FModel.UnitSymbol;
  Found := LookupType(ANode.Name + 'Attribute', At, -1);
  if Found = nil then
    Found := LookupType(ANode.Name, At, -1);
  if Found <> nil then
    Report(ANode, Found, False, False);
end;

// Reports the names inside a type.
// The parameter names of a procedural type or an indexed property: declared for the length of their list.
procedure TResolver.ParameterNames(ANode: TNode);
var
  Mark: Integer;
begin
  Mark := FLocals.Count;
  for var I := 0 to ANode.Count - 1 do
  begin
    var Param := ANode[I];
    if Param.Kind = nkParam then
      Declare(skParam, Param, nil, Param.Name);
    for var J := 0 to Param.Count - 1 do
      TypeTree(Param[J]);
  end;
  while FLocals.Count > Mark do
    FLocals.Delete(FLocals.Count - 1);
end;

procedure TResolver.TypeTree(ANode: TNode);
var
  I: Integer;
begin
  if ANode = nil then
    Exit;
  case ANode.Kind of
    nkParams:
      ParameterNames(ANode);
    nkDirective:
      // "message WM_PAINT", "dispid 1".
      for I := 0 to ANode.Count - 1 do
        Eval(ANode[I]);
    nkTypeName:
      TypeName(ANode);
    nkRoutine:
      Routine(ANode);
    nkTypeDecl:
      Declaration(ANode);
    nkConstDecl, nkVarDecl, nkField, nkEnumElement:
      begin
        var Symbol: TSymbol;
        if FByNode.TryGetValue(ANode, Symbol) then
          Report(ANode, Symbol, True, False);
        var Declared: TVal := nil;
        for I := 0 to ANode.Count - 1 do
        begin
          if (ANode[I].Kind in TypeKinds) and (ANode.Kind <> nkEnumElement) then
            Declared := TypeOfRef(FModel.RefOfNode(ANode[I], FRoutine), Symbol, nil);
          if ANode[I].Kind = nkAggregate then
            ConstantValue(ANode[I], Declared)
          else if ANode[I].Kind in ExpressionKinds then
            Eval(ANode[I])
          else
            TypeTree(ANode[I]);
        end;
      end;
    nkProperty:
      begin
        var Symbol: TSymbol;
        if FByNode.TryGetValue(ANode, Symbol) then
          Report(ANode, Symbol, True, False);
        for I := 0 to ANode.Count - 1 do
          if ANode[I].Kind = nkSpecifier then
          begin
            for var J := 0 to ANode[I].Count - 1 do
              Eval(ANode[I][J]);
          end
          else
            TypeTree(ANode[I]);
      end;
    nkResolution:
      for I := 0 to ANode.Count - 1 do
        if ANode[I].Kind = nkIdentifier then
          Eval(ANode[I]);
  else
    if ANode.Kind in ExpressionKinds then
      Eval(ANode)
    else
      for I := 0 to ANode.Count - 1 do
        TypeTree(ANode[I]);
  end;
end;

// A typed constant: the names in "(Left: 1; Right: 2)" are fields of the declared type.
procedure TResolver.ConstantValue(ANode: TNode; AType: TVal);
var
  I, J: Integer;
  Field: TSymbol;
  Item: TNode;
begin
  if ANode.Kind <> nkAggregate then
  begin
    Eval(ANode);
    Exit;
  end;
  for I := 0 to ANode.Count - 1 do
  begin
    Item := ANode[I];
    if Item.Kind = nkFieldValue then
    begin
      Field := nil;
      if AType <> nil then
        Field := FindMember(AType, Item.Name, -1, -1);
      if Field <> nil then
        Report(Item, Field, False, False);
      for J := 0 to Item.Count - 1 do
        if Field <> nil then
          ConstantValue(Item[J], TypeOfSymbol(Field, AType))
        else
          ConstantValue(Item[J], nil);
    end
    else if (AType <> nil) and (AType.Kind = vtArray) then
      ConstantValue(Item, AType.Element)
    else
      ConstantValue(Item, nil);
  end;
end;

procedure TResolver.Declaration(ANode: TNode);
var
  Symbol: TSymbol;
  I: Integer;
  Saved: TSymbol;
begin
  if not FByNode.TryGetValue(ANode, Symbol) then
    Symbol := nil;
  // A type declared inside a routine is a local name.
  if FRoutine <> nil then
  begin
    if Symbol = nil then
    begin
      // The model keeps the type, so it cannot hang below a symbol that ends with this resolver.
      var Lasting := FRoutine;
      while (Lasting <> nil) and FPool.Contains(Lasting) do
        Lasting := Lasting.Parent;
      Symbol := FModel.LocalType(ANode, Lasting);
      if (Symbol <> nil) and (Symbol.Members <> nil) then
        for var Member in Symbol.Members do
          if Member.Node <> nil then
            FByNode.AddOrSetValue(Member.Node, Member);
    end;
    if Symbol <> nil then
    begin
      FLocals.Add(Symbol);
      if (Symbol.Kind = skEnum) and (Symbol.Members <> nil) then
        for var Value in Symbol.Members do
          FLocals.Add(Value);
    end;
  end;
  Report(ANode, Symbol, True, False);
  // The names between "<" and ">" of the declaration.
  if (Symbol <> nil) and (Symbol.Members <> nil) then
    for var Member in Symbol.Members do
      if (Member.Kind = skTypeParam) and (Member.Node <> nil) then
        Report(Member.Node, Member, True, False);
  Saved := FClass;
  if (Symbol <> nil) and ((Symbol.Kind <> skType) or (Symbol.GenericParams <> nil)) then
    FClass := Symbol;
  try
    for I := 0 to ANode.Count - 1 do
      TypeTree(ANode[I]);
  finally
    FClass := Saved;
  end;
end;

procedure TResolver.Declarations(ANode: TNode);
var
  I, J: Integer;
  Child, Item: TNode;
  Previous: TVal;
begin
  Previous := nil;
  for I := 0 to ANode.Count - 1 do
  begin
    Child := ANode[I];
    if FSnapping and StartsBefore(Child) then
      Snapshot;
    var Snapping := FSnapping;
    FSnapping := FSnapping and Contains(Child);
    case Child.Kind of
      nkTypeSection:
        for J := 0 to Child.Count - 1 do
          TypeTree(Child[J]);
      nkConstSection, nkResourceStrings, nkVarSection, nkThreadVarSection:
        for J := 0 to Child.Count - 1 do
        begin
          Item := Child[J];
          if (FRoutine = nil) or not (Item.Kind in [nkVarDecl, nkConstDecl]) then
            TypeTree(Item)
          else
          begin
            // A local variable or constant.
            var Value: TVal := nil;
            for var K := 0 to Item.Count - 1 do
              if Item[K].Kind in TypeKinds then
              begin
                TypeTree(Item[K]);
                Value := TypeOfRef(FModel.RefOfNode(Item[K], FRoutine), FRoutine, nil);
                Previous := Value;
              end
              else if Item[K].Kind = nkAggregate then
                ConstantValue(Item[K], Value)
              else if Item[K].Kind = nkTypeAlias then
                // "A, B: T": the further names share the type of the first.
                Value := Previous
              else
              begin
                var Found := Eval(Item[K]);
                if Value = nil then
                  Value := Found;
              end;
            if Child.Kind in [nkVarSection, nkThreadVarSection] then
              Declare(skLocal, Item, Value, '')
            else
              Declare(skConst, Item, Value, '');
          end;
        end;
      nkRoutine:
        Routine(Child);
      nkUses:
        for J := 0 to Child.Count - 1 do
        begin
          var Used := UnitModel(Child[J].Name);
          if Used <> nil then
            Report(Child[J].Line, Child[J].Col, Length(Child[J].Name), Child[J].FileIndex, Used.UnitSymbol, False,
              False, False);
        end;
      nkBlock, nkAsmBlock:
        Statement(Child);
      nkExports:
        for J := 0 to Child.Count - 1 do
          Eval(Child[J]);
    end;
    FSnapping := Snapping;
  end;
end;

procedure TResolver.Body(ANode: TNode);
begin
  Declarations(ANode);
end;

procedure TResolver.Routine(ANode: TNode);
var
  Symbol, SavedClass, SavedRoutine, Qualifier: TSymbol;
  I, J, Mark: Integer;
  Child, Param: TNode;
  HasParams, Local, IsBody: Boolean;
  ResultNode: TNode;
  Previous: TVal;
begin
  Previous := nil;
  var Uncertain := FUnknownWith;
  if not FByNode.TryGetValue(ANode, Symbol) then
    Symbol := nil;
  IsBody := ANode.Has(nkBlock) or ANode.Has(nkAsmBlock);
  Local := Symbol = nil;
  SavedClass := FClass;
  SavedRoutine := FRoutine;
  Mark := FLocals.Count;
  try
    if Local then
    begin
      // A nested routine is a name of the surrounding one.
      var Result_: TVal := nil;
      Child := ANode.Find(nkResult);
      if (Child <> nil) and (Child.Count > 0) then
        Result_ := TypeOfRef(FModel.RefOfNode(Child[Child.Count - 1], FRoutine), FRoutine, nil);
      Symbol := Declare(skRoutine, ANode, Result_, RoutineSignature(ANode));
      Symbol.ImplLine := ANode.Line;
      Symbol.ImplCol := ANode.Col;
      Symbol.ImplEndLine := ANode.EndLine;
      Mark := FLocals.Count;
    end
    else
      Report(ANode, Symbol, True, False);
    // The types in front of the name: "TOuter.TInner.Method".
    Qualifier := nil;
    for I := 0 to ANode.Count - 1 do
      if (ANode[I].Kind = nkIdentifier) and (ANode[I].Name <> '') then
      begin
        if Qualifier = nil then
          Qualifier := LookupType(ANode[I].Name, FModel.UnitSymbol, -1)
        else
          Qualifier := Qualifier.FindMember(ANode[I].Name);
        Report(ANode[I], Qualifier, False, False);
      end
      else if ANode[I].Kind = nkDirective then
        TypeTree(ANode[I]);
    if (Symbol.Parent <> nil) and Symbol.Parent.IsType then
      FClass := Symbol.Parent;
    FRoutine := Symbol;
    // A method whose class was not found, as some of generic classes: its members are unknown.
    for I := 0 to ANode.Count - 1 do
      if (ANode[I].Kind = nkIdentifier) and (ANode[I].Name <> '') and (FClass = nil) then
      begin
        Inc(FUnknownWith);
        Break;
      end;
    if (FClass <> nil) and IsBody then
    begin
      var Self_ := TNode.Create(nkIdentifier, 'Self');
      try
        var Kind := vtInstance;
        if sfClassMember in Symbol.Flags then
          Kind := vtMeta;
        var Target := NewVal(Kind, FClass);
        if FClass.Kind = skHelper then
          Target := TypeOfRef(FClass.HelperFor, FClass, nil);
        Declare(skLocal, Self_, Target, 'Self: ' + FClass.Name);
      finally
        Self_.Free;
      end;
    end;
    for I := 0 to ANode.Count - 1 do
      if ANode[I].Kind = nkGenericParams then
        for J := 0 to ANode[I].Count - 1 do
        begin
          var Parameter := Declare(skTypeParam, ANode[I][J], nil, ANode[I][J].Name);
          FLocalTypes.AddOrSetValue(Parameter, NewVal(vtMeta, Parameter));
        end;
    HasParams := False;
    ResultNode := nil;
    for I := 0 to ANode.Count - 1 do
    begin
      Child := ANode[I];
      if Child.Kind = nkParams then
        for J := 0 to Child.Count - 1 do
        begin
          Param := Child[J];
          if Param.Kind <> nkParam then
            Continue;
          HasParams := True;
          var Value: TVal := nil;
          for var K := 0 to Param.Count - 1 do
            if Param[K].Kind in TypeKinds then
            begin
              TypeTree(Param[K]);
              Value := TypeOfRef(FModel.RefOfNode(Param[K], Symbol), Symbol, nil);
              Previous := Value;
            end
            else if Param[K].Kind = nkTypeAlias then
              Value := Previous
            else if Param[K].Kind <> nkDirective then
              Eval(Param[K]);
          Declare(skParam, Param, Value, '');
        end
      else if (Child.Kind = nkResult) and (Child.Count > 0) then
      begin
        ResultNode := Child[Child.Count - 1];
        TypeTree(ResultNode);
      end;
    end;
    if not IsBody then
      Exit;
    // The heading of the implementation may leave parameters and result out.
    if not HasParams and (Symbol.Members <> nil) then
      for var Member in Symbol.Members do
        if Member.Kind = skParam then
          FLocals.Add(Member);
    if (ResultNode <> nil) or (sfFunction in Symbol.Flags) then
    begin
      var Result_ := TNode.Create(nkIdentifier, 'Result');
      try
        var Value: TVal;
        if ResultNode <> nil then
          Value := TypeOfRef(FModel.RefOfNode(ResultNode, Symbol), Symbol, nil)
        else
          Value := TypeOfRef(Symbol.TypeRef, Symbol, nil);
        Declare(skLocal, Result_, Value, '');
      finally
        Result_.Free;
      end;
    end;
    Body(ANode);
    if FSnapping and Contains(ANode) and not ANode.Has(nkBlock) then
      Snapshot;
  finally
    PopLocals(Mark);
    FClass := SavedClass;
    FUnknownWith := Uncertain;
    FRoutine := SavedRoutine;
  end;
end;

function TResolver.ElementOfLoop(ACollection: TVal): TVal;
var
  Enumerator, Current: TSymbol;
begin
  Result := nil;
  if ACollection = nil then
    Exit;
  case ACollection.Kind of
    vtArray, vtSet:
      Result := ACollection.Element;
    vtBuiltin:
      if ContainsText(ACollection.Name, 'string') then
        Result := NewVal(vtBuiltin, nil, 'Char');
    vtMeta:
      // "for Kind in TColor" runs over all values.
      Result := NewVal(vtInstance, ACollection.Symbol);
    vtInstance:
      begin
        Enumerator := FindMember(ACollection, 'GetEnumerator', 0, -1);
        if Enumerator <> nil then
        begin
          var Value := TypeOfSymbol(Enumerator, ACollection);
          Current := FindMember(Value, 'Current', -1, -1);
          if Current <> nil then
            Result := TypeOfSymbol(Current, Value);
        end;
      end;
  end;
end;

procedure TResolver.Statements(ANode: TNode);
var
  I, Mark: Integer;
begin
  Mark := FLocals.Count;
  for I := 0 to ANode.Count - 1 do
  begin
    if FSnapping and StartsBefore(ANode[I]) then
      Snapshot;
    var Snapping := FSnapping;
    FSnapping := FSnapping and Contains(ANode[I]);
    Statement(ANode[I]);
    FSnapping := Snapping;
  end;
  // Behind the last statement everything it declared is visible.
  if FSnapping and Contains(ANode) and ((ANode.Count = 0) or not Contains(ANode[ANode.Count - 1])) then
    Snapshot;
  PopLocals(Mark);
end;

procedure TResolver.Statement(ANode: TNode);
var
  I, Mark: Integer;
  Value: TVal;
begin
  if (ANode = nil) or (FDepth > MaxWalkDepth) then
    Exit;
  Inc(FDepth);
  try
    case ANode.Kind of
      nkBlock, nkElse, nkExcept, nkFinally, nkInitialization, nkFinalization, nkRepeat:
        Statements(ANode);
      nkInlineVar, nkInlineConst:
        begin
          Value := nil;
          for I := 0 to ANode.Count - 1 do
            if ANode[I].Kind in TypeKinds then
            begin
              TypeTree(ANode[I]);
              Value := TypeOfRef(FModel.RefOfNode(ANode[I], FRoutine), FRoutine, nil);
            end
            else if ANode[I].Kind <> nkVarDecl then
            begin
              var Found := Eval(ANode[I]);
              if Value = nil then
                Value := Found;
            end;
          for I := 0 to ANode.Count - 1 do
            if ANode[I].Kind = nkVarDecl then
              if ANode.Kind = nkInlineVar then
                Declare(skLocal, ANode[I], Value, '')
              else
                Declare(skConst, ANode[I], Value, '');
        end;
      nkAssign:
        begin
          var Saved := FVisit;
          var Target := ANode[0];
          // The last name of the target is written.
          if Assigned(Saved) then
            FVisit :=
              procedure(const AOccurrence: TOccurrence)
              var
                Item: TOccurrence;
              begin
                Item := AOccurrence;
                if (Item.Line = Target.Line) and (Item.Col = Target.Col) then
                  Item.IsWrite := True;
                Saved(Item);
              end;
          try
            Value := Eval(Target);
          finally
            FVisit := Saved;
          end;
          var Given := Eval(ANode[1]);
          if Assigned(FOnAssign) and Assigned(Saved) then
            FOnAssign(Target, ANode[1], Value, Given);
        end;
      nkFor, nkForIn:
        begin
          Mark := FLocals.Count;
          if ANode.Count >= 2 then
          begin
            Value := Eval(ANode[1]);
            if ANode.Kind = nkForIn then
              Value := ElementOfLoop(Value);
            if ANode[0].Kind = nkInlineVar then
            begin
              for I := 0 to ANode[0].Count - 1 do
                if ANode[0][I].Kind in TypeKinds then
                begin
                  TypeTree(ANode[0][I]);
                  Value := TypeOfRef(FModel.RefOfNode(ANode[0][I], FRoutine), FRoutine, nil);
                end;
              if ANode[0].Count > 0 then
                Declare(skLocal, ANode[0][0], Value, '');
            end
            else
              Eval(ANode[0]);
            for I := 2 to ANode.Count - 1 do
              if ANode[I].Kind in ExpressionKinds then
                Eval(ANode[I])
              else
              begin
                if FSnapping and StartsBefore(ANode[I]) then
                  Snapshot;
                Statement(ANode[I]);
              end;
          end;
          PopLocals(Mark);
        end;
      nkWith:
        begin
          var Count := FWiths.Count;
          var Unknown_ := FUnknownWith;
          for I := 0 to ANode.Count - 2 do
          begin
            Value := Eval(ANode[I]);
            if Value <> nil then
              begin
                FWiths.Add(Value);
                FWithLocals.Add(FLocals.Count);
              end;
            if (Value = nil) or (Value.Symbol = nil) or not IsComplete(Value.Symbol) then
              Inc(FUnknownWith);
          end;
          if ANode.Count > 0 then
          begin
            if FSnapping and StartsBefore(ANode[ANode.Count - 1]) then
              Snapshot;
            Statement(ANode[ANode.Count - 1]);
          end;
          while FWiths.Count > Count do
          begin
            FWiths.Delete(FWiths.Count - 1);
            FWithLocals.Delete(FWithLocals.Count - 1);
          end;
          FUnknownWith := Unknown_;
        end;
      nkHandler:
        begin
          Mark := FLocals.Count;
          for I := 0 to ANode.Count - 1 do
            if ANode[I].Kind = nkTypeName then
            begin
              TypeName(ANode[I]);
              Value := TypeOfRef(FModel.RefOfNode(ANode[I], FRoutine), FRoutine, nil);
              if ANode.Name <> '' then
              begin
                var Holder := TNode.Create(nkIdentifier, ANode.Name);
                try
                  Holder.Line := ANode.Line;
                  Holder.Col := ANode.Col;
                  Holder.FileIndex := ANode.FileIndex;
                  Declare(skLocal, Holder, Value, '');
                finally
                  Holder.Free;
                end;
              end;
            end
            else
            begin
              if FSnapping and StartsBefore(ANode[I]) then
                Snapshot;
              Statement(ANode[I]);
            end;
          PopLocals(Mark);
        end;
      nkAsmBlock, nkGoto:
        ;
      nkExpressionStatement:
        if ANode.Count > 0 then
          Eval(ANode[0]);
    else
      if ANode.Kind in ExpressionKinds then
        Eval(ANode)
      else
        for I := 0 to ANode.Count - 1 do
        begin
          if FSnapping and StartsBefore(ANode[I]) and not (ANode[I].Kind in ExpressionKinds) then
            Snapshot;
          var Snapping := FSnapping;
          FSnapping := FSnapping and Contains(ANode[I]);
          Statement(ANode[I]);
          FSnapping := Snapping;
        end;
    end;
  finally
    Dec(FDepth);
  end;
end;

// A name was found: report it and give the type it stands for.
function TResolver.Use(ANode: TNode; ASymbol: TSymbol; AOwner: TVal; AArguments: Integer): TVal;
begin
  if ASymbol = nil then
    Exit(nil);
  Report(ANode, ASymbol, False, ASymbol.IsRoutine);
  if (AArguments >= 0) and Assigned(FOnCall) and Assigned(FVisit) then
    FOnCall(ANode, ASymbol, AArguments);
  Result := TypeOfSymbol(ASymbol, AOwner);
  // "Max(A, B)" without type arguments: the parameter of the result type shows what it stands for.
  if (Result <> nil) and ASymbol.IsRoutine and (Result.Symbol <> nil) and (Result.Symbol.Kind = skTypeParam) and
    (ASymbol.Members <> nil) and (Length(FArgumentTypes) = AArguments) then
  begin
    var Index := 0;
    for var Member in ASymbol.Members do
    begin
      if Member.Kind <> skParam then
        Continue;
      // "nil" says nothing about the type.
      if (Index <= High(FArgumentTypes)) and (FArgumentTypes[Index] <> nil) and (Member.TypeRef <> nil) and
        not ((FArgumentTypes[Index].Kind = vtPointer) and (FArgumentTypes[Index].Element = nil)) and
        SameText(Member.TypeRef.Name, Result.Symbol.Name) then
        Exit(FArgumentTypes[Index]);
      Inc(Index);
    end;
  end;
  if (AArguments < 0) or (Result = nil) then
    Exit;
  // A call: a type name casts, a variable of a procedural type is called.
  if ASymbol.IsType then
  begin
    if Result.Kind = vtMeta then
      Result := Instance(Result.Symbol, AOwner);
  end
  else if not ASymbol.IsRoutine and (Result.Kind = vtProc) then
    Result := Result.Element;
end;

function TResolver.EvalName(ANode: TNode; AArguments, AArity: Integer): TVal;
var
  Symbol: TSymbol;
  Owner: TVal;
  Name: string;
begin
  Name := LowerCase(ANode.Name);
  Symbol := Find(ANode.Name, AArguments, AArity, Owner);
  if Symbol <> nil then
    Exit(Use(ANode, Symbol, Owner, AArguments));
  if MatchStr(Name, BuiltinTypes) then
    Exit(NewVal(vtBuiltin, nil, ANode.Name));
  if (Name = 'true') or (Name = 'false') then
    Exit(NewVal(vtBuiltin, nil, 'Boolean'));
  Result := nil;
  Miss(ANode);
end;

function TResolver.EvalMember(ANode: TNode; AArguments, AArity: Integer): TVal;
var
  Base: TVal;
  Symbol: TSymbol;
  Qualifier: string;
  Owner: TVal;
begin
  Base := nil;
  // "System.SysUtils.Format": a unit name in front of the member.
  Qualifier := NodeText(ANode[0]);
  if (ANode[0].Kind in [nkIdentifier, nkMember]) and IsUsedUnit(Qualifier) then
  begin
    var First := Qualifier.Split(['.'])[0];
    if Find(First, -1, -1, Owner) = nil then
      Base := NewVal(vtUnit, nil, Qualifier)
    else if (ANode[0].Kind = nkMember) or (Find(First, -1, -1, Owner).Kind = skUnit) then
      Base := NewVal(vtUnit, nil, Qualifier);
  end;
  if Base = nil then
    Base := Eval(ANode[0]);
  if Base = nil then
    Exit(nil);
  // "Factory.Name": a function reference is called before its member is taken.
  if (Base.Kind = vtProc) and (Base.Element <> nil) then
    Base := Base.Element;
  if Base.Kind = vtUnit then
  begin
    var Used := UnitModel(Base.Name);
    var Part := ANode[0];
    while (Used <> nil) and (Part.Kind in [nkIdentifier, nkMember]) do
    begin
      Report(Part, Used.UnitSymbol, False, False);
      if Part.Kind = nkIdentifier then
        Break;
      Part := Part[0];
    end;
  end;
  Symbol := FindMember(Base, ANode.Name, AArguments, AArity);
  if Symbol = nil then
  begin
    // Members every class reference and interface have without declaring them.
    if SameText(ANode.Name, 'Create') and (Base.Kind = vtMeta) then
      Exit(NewVal(vtInstance, Base.Symbol));
    // Dynamic arrays have a constructor of the compiler.
    if SameText(ANode.Name, 'Create') and (Base.Kind = vtArray) then
      Exit(Base);
    // Members of an unknown type say nothing about the name.
    if (Base.Kind in [vtInstance, vtMeta]) then
    begin
      // Without a symbol there is no list of members to be certain about.
      if Base.Symbol <> nil then
      begin
        FMissBase := Base.Symbol;
        Miss(ANode);
        FMissBase := nil;
      end;
    end
    else if Base.Kind = vtUnit then
      Miss(ANode)
    else if (Base.Kind = vtBuiltin) and Assigned(FOnUnknownMember) then
      FOnUnknownMember(ANode);
    Exit(nil);
  end;
  // A constructor called on a class gives an instance of that class, not of the declaring one.
  if Symbol.Kind = skConstructor then
  begin
    Report(ANode, Symbol, False, True);
    if Base.Kind = vtMeta then
    begin
      Result := NewVal(vtInstance, Base.Symbol);
      Result.Bindings := nil;
      if Base.Bindings <> nil then
        Result.Bindings := TDictionary<string, TVal>.Create(Base.Bindings);
      Exit;
    end;
    Exit(Base);
  end;
  Result := Use(ANode, Symbol, Base, AArguments);
end;

// The type of an expression; the names inside are reported. AArguments is the number of call arguments.
function TResolver.Eval(ANode: TNode; AArguments: Integer): TVal;
begin
  Result := EvalNode(ANode, AArguments);
  if Assigned(FOnEvaluated) and (ANode <> nil) then
    FOnEvaluated(ANode, Result);
end;

function TResolver.EvalNode(ANode: TNode; AArguments: Integer): TVal;
var
  I: Integer;
  Value, Previous: TVal;
begin
  Result := nil;
  Previous := nil;
  if (ANode = nil) or (FDepth > MaxWalkDepth) then
    Exit;
  Inc(FDepth);
  try
    case ANode.Kind of
      nkIdentifier:
        Result := EvalName(ANode, AArguments, -1);
      nkMember:
        Result := EvalMember(ANode, AArguments, -1);
      nkNumber:
        if ANode.Name.StartsWith('$') or (Pos('.', ANode.Name) = 0) then
          Result := NewVal(vtBuiltin, nil, 'Integer')
        else
          Result := NewVal(vtBuiltin, nil, 'Double');
      nkString:
        if (Length(ANode.Name) = 3) and ANode.Name.StartsWith('''') then
          Result := NewVal(vtBuiltin, nil, 'Char')
        else
          Result := NewVal(vtBuiltin, nil, 'string');
      nkNil:
        Result := NewVal(vtPointer);
      nkParen:
        Result := Eval(ANode[0], AArguments);
      nkCall:
        begin
          var First: TVal := nil;
          var Second: TVal := nil;
          var Types: TArray<TVal>;
          SetLength(Types, ANode.Count - 1);
          for I := 1 to ANode.Count - 1 do
          begin
            Value := Eval(ANode[I]);
            Types[I - 1] := Value;
            if I = 1 then
              First := Value
            else if I = 2 then
              Second := Value;
          end;
          var Callee := ANode[0];
          var Outer := FArgumentTypes;
          FArgumentTypes := Types;
          try
            Result := Eval(Callee, ANode.Count - 1);
          finally
            FArgumentTypes := Outer;
          end;
          // Intrinsics of the compiler have no declaration.
          if (Result = nil) and (Callee.Kind = nkIdentifier) then
          begin
            var Name := LowerCase(Callee.Name);
            if MatchStr(Name, IntegerRoutines) then
              Result := NewVal(vtBuiltin, nil, 'Integer')
            else if MatchStr(Name, ArgumentRoutines) then
            begin
              Result := First;
              if (Name = 'default') and (Result <> nil) and (Result.Kind = vtMeta) then
                Result := Instance(Result.Symbol, nil);
            end
            else if Name = 'chr' then
              Result := NewVal(vtBuiltin, nil, 'Char')
            else if Name = 'assigned' then
              Result := NewVal(vtBuiltin, nil, 'Boolean')
            else if (Name = 'atomicexchange') and (Second <> nil) then
              Result := Second;
          end;
        end;
      nkIndex:
        begin
          Value := Eval(ANode[0]);
          for I := 1 to ANode.Count - 1 do
            Eval(ANode[I]);
          if Value <> nil then
            case Value.Kind of
              vtArray:
                begin
                  Result := Value.Element;
                  // "A[I, J]" of a nested array.
                  for I := 2 to ANode.Count - 1 do
                    if (Result <> nil) and (Result.Kind = vtArray) then
                      Result := Result.Element;
                end;
              vtPointer:
                if (Value.Element <> nil) and (Value.Element.Kind = vtArray) then
                  Result := Value.Element.Element
                else
                  Result := Value.Element;
              vtBuiltin:
                if ContainsText(Value.Name, 'PAnsiChar') then
                  Result := NewVal(vtBuiltin, nil, 'AnsiChar')
                else
                  Result := NewVal(vtBuiltin, nil, 'Char');
              vtInstance:
                begin
                  // A property with parameters was already evaluated to its type; otherwise the default one.
                  var Current := Value.Symbol;
                  var Depth := 0;
                  Result := Value;
                  while (Current <> nil) and (Depth < 64) do
                  begin
                    if Current.Members <> nil then
                      for var Member in Current.Members do
                        if (Member.Kind = skProperty) and (sfDefaultProperty in Member.Flags) then
                          Exit(TypeOfSymbol(Member, Value));
                    Current := Ancestor(Current);
                    Inc(Depth);
                  end;
                end;
            end;
        end;
      nkDeref:
        begin
          Value := Eval(ANode[0]);
          if Value <> nil then
            if Value.Kind = vtPointer then
              Result := Value.Element
            else if (Value.Kind = vtBuiltin) and SameText(Value.Name, 'PChar') then
              Result := NewVal(vtBuiltin, nil, 'Char');
        end;
      nkAddressOf:
        begin
          Value := Eval(ANode[0]);
          Result := NewVal(vtPointer);
          Result.Element := Value;
        end;
      nkUnary:
        Result := Eval(ANode[0]);
      nkBinary:
        begin
          Value := Eval(ANode[0]);
          if (ANode.Name = 'as') and (ANode.Count > 1) then
          begin
            Result := Eval(ANode[1]);
            if (Result <> nil) and (Result.Kind = vtMeta) then
              Result := Instance(Result.Symbol, nil);
            Exit;
          end;
          Result := Eval(ANode[1]);
          if MatchStr(ANode.Name, ['=', '<>', '<', '>', '<=', '>=', 'in', 'not in', 'is', 'is not']) then
            Result := NewVal(vtBuiltin, nil, 'Boolean')
          else if (Value <> nil) and not ((ANode.Name = '/') or (ANode.Name = '+') and (Value.Kind = vtBuiltin) and
            SameText(Value.Name, 'Char')) then
            Result := Value
          else if ANode.Name = '/' then
            Result := NewVal(vtBuiltin, nil, 'Double')
          else if ANode.Name = '+' then
            Result := NewVal(vtBuiltin, nil, 'string');
        end;
      nkConditional:
        begin
          Eval(ANode[0]);
          Result := Eval(ANode[1]);
          Value := Eval(ANode[2]);
          if Result = nil then
            Result := Value;
        end;
      nkGeneric:
        begin
          var Target := ANode[0];
          var Count := ANode.Count - 1;
          if Target.Kind = nkMember then
            Value := EvalMember(Target, AArguments, Count)
          else if Target.Kind = nkIdentifier then
            Value := EvalName(Target, AArguments, Count)
          else
            Value := Eval(Target);
          var Arguments := TList<TVal>.Create;
          try
            for I := 1 to ANode.Count - 1 do
            begin
              TypeTree(ANode[I]);
              Arguments.Add(TypeOfRef(FModel.RefOfNode(ANode[I], FClass), FClass, nil));
            end;
            Result := Value;
            // "TArray<string>.Create" names an array type of the compiler.
            if (Target.Kind = nkIdentifier) and SameText(Target.Name, 'TArray') and (Arguments.Count = 1) and
              ((Value = nil) or (Value.Kind in [vtBuiltin, vtArray])) then
            begin
              Result := NewVal(vtArray);
              Result.Element := Arguments[0];
            end
            else if (Value <> nil) and (Value.Kind in [vtMeta, vtInstance]) and (Value.Symbol <> nil) and
              (Value.Symbol.GenericParams <> nil) then
            begin
              Result := NewVal(Value.Kind, Value.Symbol);
              Result.Bindings := TDictionary<string, TVal>.Create;
              for I := 0 to Arguments.Count - 1 do
                if I <= High(Value.Symbol.GenericParams) then
                  Result.Bindings.AddOrSetValue(LowerCase(Value.Symbol.GenericParams[I]), Arguments[I]);
            end
            // A generic method whose result is its type parameter: "Get<TForm>".
            else if (Value <> nil) and (Value.Kind in [vtMeta, vtInstance]) and (Value.Symbol <> nil) and
              (Value.Symbol.Kind = skTypeParam) and (Arguments.Count > 0) then
              Result := Arguments[0];
          finally
            Arguments.Free;
          end;
        end;
      nkInherited:
        if ANode.Count > 0 then
        begin
          var Target := ANode[0];
          var Count := -1;
          if Target.Kind = nkGeneric then
            Target := Target[0];
          if (FClass <> nil) and (Target.Kind = nkIdentifier) then
          begin
            var Base := NewVal(vtInstance, Ancestor(FClass));
            var Member := FindMember(Base, Target.Name, AArguments, Count);
            if Member <> nil then
              Result := Use(Target, Member, Base, AArguments);
          end;
        end
        else if (FClass <> nil) and (FRoutine <> nil) then
        begin
          var Member := FindMember(NewVal(vtInstance, Ancestor(FClass)), FRoutine.Name, -1, -1);
          if Member <> nil then
          begin
            Report(ANode.Line, ANode.Col, Length('inherited'), ANode.FileIndex, Member, False, True, False);
            Result := TypeOfSymbol(Member, nil);
          end;
        end;
      nkAnonymousMethod:
        begin
          var Mark := FLocals.Count;
          var Outer := FRoutine;
          // Outside of routines, as in "initialization", its variables are local all the same.
          if FRoutine = nil then
            FRoutine := FModel.UnitSymbol;
          Result := NewVal(vtProc);
          for I := 0 to ANode.Count - 1 do
            if ANode[I].Kind = nkParams then
              for var J := 0 to ANode[I].Count - 1 do
              begin
                var Param := ANode[I][J];
                if Param.Kind <> nkParam then
                  Continue;
                Value := nil;
                for var K := 0 to Param.Count - 1 do
                  if Param[K].Kind in TypeKinds then
                  begin
                    TypeTree(Param[K]);
                    Value := TypeOfRef(FModel.RefOfNode(Param[K], FRoutine), FRoutine, nil);
                    Previous := Value;
                  end
                  else if Param[K].Kind = nkTypeAlias then
                    Value := Previous;
                Declare(skParam, Param, Value, '');
              end
            else if (ANode[I].Kind = nkResult) and (ANode[I].Count > 0) then
            begin
              TypeTree(ANode[I][0]);
              Result.Element := TypeOfRef(FModel.RefOfNode(ANode[I][0], FRoutine), FRoutine, nil);
              var Holder := TNode.Create(nkIdentifier, 'Result');
              try
                Declare(skLocal, Holder, Result.Element, '');
              finally
                Holder.Free;
              end;
            end;
          if FSnapping and StartsBefore(ANode) then
            Snapshot;
          Declarations(ANode);
          PopLocals(Mark);
          FRoutine := Outer;
        end;
      nkTypeName:
        TypeName(ANode);
      nkFieldValue:
        for I := 0 to ANode.Count - 1 do
          Eval(ANode[I]);
    else
      for I := 0 to ANode.Count - 1 do
      begin
        Value := Eval(ANode[I]);
        if (I = 0) and (ANode.Kind = nkSet) then
        begin
          Result := NewVal(vtSet);
          Result.Element := Value;
        end
        else if (I = 0) and (ANode.Kind in [nkFormatArg, nkNamedArg, nkRange]) then
          Result := Value;
      end;
    end;
  finally
    Dec(FDepth);
  end;
end;

{ Contexts }

function TResolver.Contains(ANode: TNode): Boolean;
begin
  Result := (FWantLine > 0) and (ANode.FileIndex = 0) and
    ((ANode.StartLine < FWantLine) or (ANode.StartLine = FWantLine) and (ANode.StartCol <= FWantCol)) and
    ((ANode.EndLine > FWantLine) or (ANode.EndLine = FWantLine) and (ANode.EndCol >= FWantCol));
end;

function TResolver.StartsBefore(ANode: TNode): Boolean;
begin
  Result := (ANode.FileIndex = 0) and
    ((ANode.StartLine < FWantLine) or (ANode.StartLine = FWantLine) and (ANode.StartCol <= FWantCol));
end;

procedure TResolver.Snapshot;
begin
  FContext.Locals := FLocals.ToArray;
  FContext.ClassSymbol := FClass;
  FContext.Routine := FRoutine;
  FContext.Withs := FWiths.ToArray;
end;

procedure TResolver.Prepare(AModel: TUnitModel);
var
  Item: TSymbol;
begin
  FModel := AModel;
  FUnits.Clear;
  FUnits.Add(LowerCase(AModel.Name), AModel);
  FHelpers.Clear;
  FUsed.Clear;
  FActiveHelpers.Clear;
  FLocals.Clear;
  FLocalTypes.Clear;
  FWiths.Clear;
  FClass := nil;
  FRoutine := nil;
  FDepth := 0;
  FByNode.Clear;
  for Item in AModel.Symbols do
  begin
    if Item.Node <> nil then
      FByNode.AddOrSetValue(Item.Node, Item);
    if Item.Body <> nil then
      FByNode.AddOrSetValue(Item.Body, Item);
  end;
end;

procedure TResolver.Run;
var
  Root, Section: TNode;
  I: Integer;
begin
  Root := FModel.Parsed.Root;
  case Root.Kind of
    nkUnit:
      for I := 0 to Root.Count - 1 do
      begin
        Section := Root[I];
        if FSnapping and StartsBefore(Section) then
          Snapshot;
        var Snapping := FSnapping;
        FSnapping := FSnapping and Contains(Section);
        case Section.Kind of
          nkInterfaceSection, nkImplementationSection:
            Declarations(Section);
          nkInitialization, nkFinalization:
            Statements(Section);
        end;
        FSnapping := Snapping;
      end;
  else
    Declarations(Root);
  end;
  Attributes(Root);
end;

// Attributes stand before types and members alike, so they are collected from the whole tree.
procedure TResolver.Attributes(ANode: TNode);
var
  I: Integer;
begin
  if ANode.Kind = nkAttribute then
  begin
    Attribute(ANode);
    for I := 0 to ANode.Count - 1 do
      Eval(ANode[I]);
  end
  else
    for I := 0 to ANode.Count - 1 do
      Attributes(ANode[I]);
end;

procedure TResolver.Walk(AModel: TUnitModel; const AVisit: TOccurrenceProc);
begin
  if AModel.Parsed = nil then
    Exit;
  Prepare(AModel);
  FVisit := AVisit;
  FWantLine := 0;
  FSnapping := False;
  try
    Run;
  finally
    FVisit := nil;
  end;
end;

function TResolver.ContextAt(AModel: TUnitModel; ALine, ACol: Integer): TContext;
begin
  Result := Default(TContext);
  Result.Model := AModel;
  if AModel.Parsed = nil then
    Exit;
  Prepare(AModel);
  FVisit := nil;
  FWantLine := ALine;
  FWantCol := ACol;
  FContext := Result;
  FSnapping := True;
  try
    Run;
  finally
    FSnapping := False;
    FWantLine := 0;
  end;
  Result := FContext;
end;

function TResolver.TypeOfExpression(const AContext: TContext; AExpression: TNode): TVal;
var
  Item: TSymbol;
begin
  // The scope of the context replaces the one of a walk; local types stay known from ContextAt.
  FModel := AContext.Model;
  FLocals.Clear;
  for Item in AContext.Locals do
    FLocals.Add(Item);
  FWiths.Clear;
  for var Value in AContext.Withs do
    FWiths.Add(Value);
  FClass := AContext.ClassSymbol;
  FRoutine := AContext.Routine;
  FVisit := nil;
  FDepth := 0;
  Result := Eval(AExpression);
end;

function TResolver.SymbolOfExpression(const AContext: TContext; AExpression: TNode): TSymbol;
var
  Found: TSymbol;
  Wanted: TNode;
begin
  Found := nil;
  Wanted := AExpression;
  while (Wanted <> nil) and (Wanted.Kind in [nkCall, nkGeneric, nkParen]) do
    Wanted := Wanted[0];
  if Wanted = nil then
    Exit(nil);
  TypeOfExpression(AContext, nil);
  FVisit :=
    procedure(const AOccurrence: TOccurrence)
    begin
      if (AOccurrence.Line = Wanted.Line) and (AOccurrence.Col = Wanted.Col) then
        Found := AOccurrence.Symbol;
    end;
  try
    Eval(AExpression);
  finally
    FVisit := nil;
  end;
  Result := Found;
end;

function TResolver.Overloads(ASymbol: TSymbol): TArray<TSymbol>;
var
  List: TList<TSymbol>;
  Item: TSymbol;
begin
  Result := [ASymbol];
  if not ASymbol.IsRoutine then
    Exit;
  if (ASymbol.Parent <> nil) and (ASymbol.Parent.Kind <> skUnit) then
    List := ASymbol.Parent.MembersNamed(ASymbol.Name)
  else if sfInterface in ASymbol.Flags then
    List := ASymbol.Owner.Interface_.Named(ASymbol.Name)
  else
    List := ASymbol.Owner.Implementation_.Named(ASymbol.Name);
  if (List <> nil) and (List.Count > 1) then
  begin
    Result := [];
    for Item in List do
      if Item.IsRoutine then
        Result := Result + [Item];
  end;
end;

function TResolver.Members(const AContext: TContext; AValue: TVal): TArray<TSymbol>;
var
  Seen: TDictionary<string, TSymbol>;
  List: TList<TSymbol>;

  // Whether the class of the context is the type or one of its descendants.
  function Within(AType: TSymbol): Boolean;
  var
    Current: TSymbol;
    Depth: Integer;
  begin
    Current := AContext.ClassSymbol;
    Depth := 0;
    while (Current <> nil) and (Depth < 64) do
    begin
      if Current = AType then
        Exit(True);
      Current := Ancestor(Current);
      Inc(Depth);
    end;
    Result := False;
  end;

  procedure Add(ASymbol: TSymbol; AOwnUnit: Boolean);
  var
    Key: string;
  begin
    // Names with leading underscores and the C++ placeholders are plumbing of the run-time library.
    if (ASymbol.Name = '') or (ASymbol.Kind = skTypeParam) or
      not AOwnUnit and (ASymbol.Name.StartsWith('__') or ASymbol.Name.StartsWith('CPP_ABI')) then
      Exit;
    // Strict members show inside their class only, private ones inside their unit, protected ones also in
    // descendants.
    case ASymbol.Visibility of
      visStrictPrivate:
        if AContext.ClassSymbol <> ASymbol.Parent then
          Exit;
      visPrivate:
        if not AOwnUnit then
          Exit;
      visStrictProtected:
        if not Within(ASymbol.Parent) then
          Exit;
      visProtected:
        if not AOwnUnit and not Within(ASymbol.Parent) then
          Exit;
    end;
    Key := LowerCase(ASymbol.Name);
    if not Seen.ContainsKey(Key) then
    begin
      Seen.Add(Key, ASymbol);
      List.Add(ASymbol);
    end;
  end;

  procedure AddType(AType: TSymbol);
  var
    Current, Helper, Item: TSymbol;
    Depth: Integer;
  begin
    Current := AType;
    Depth := 0;
    while (Current <> nil) and (Depth < 64) do
    begin
      for Helper in HelpersFor(Current, '') do
        if Helper.Members <> nil then
          for Item in Helper.Members do
            Add(Item, Item.Owner = FModel);
      if Current.Members <> nil then
        for Item in Current.Members do
          Add(Item, Item.Owner = FModel);
      if Current.Kind in [skClass, skInterface, skObject] then
        Current := Ancestor(Current)
      else
        Current := nil;
      Inc(Depth);
    end;
  end;

var
  Helper, Item: TSymbol;
  Model: TUnitModel;
begin
  Result := nil;
  if AValue = nil then
    Exit;
  FModel := AContext.Model;
  FDepth := 0;
  Seen := TDictionary<string, TSymbol>.Create;
  List := TList<TSymbol>.Create;
  try
    case AValue.Kind of
      vtUnit:
        begin
          Model := UnitModel(AValue.Name);
          if Model <> nil then
            for Item in Model.Interface_.Items do
              Add(Item, False);
        end;
      vtPointer:
        if AValue.Element <> nil then
          Exit(Members(AContext, AValue.Element));
      vtBuiltin:
        for Helper in HelpersFor(nil, AValue.Name) do
          if Helper.Members <> nil then
            for Item in Helper.Members do
              Add(Item, False);
      vtClassOf:
        if (AValue.Element <> nil) and (AValue.Element.Symbol <> nil) then
          Exit(Members(AContext, NewVal(vtMeta, AValue.Element.Symbol)));
      vtInstance, vtMeta:
        if AValue.Symbol <> nil then
          AddType(AValue.Symbol);
    end;
    // On a class reference only class members, constructors, types, constants and enum values make sense.
    if (AValue.Kind = vtMeta) and (AValue.Symbol <> nil) then
      for var I := List.Count - 1 downto 0 do
      begin
        Item := List[I];
        if not ((Item.Kind in [skConstructor, skEnumValue, skConst]) or Item.IsType or
          (sfClassMember in Item.Flags)) then
          List.Delete(I);
      end;
    Result := List.ToArray;
  finally
    List.Free;
    Seen.Free;
  end;
end;

function TResolver.Visible(const AContext: TContext): TArray<TSymbol>;
var
  Seen: TDictionary<string, TSymbol>;
  List: TList<TSymbol>;

  procedure Add(ASymbol: TSymbol);
  var
    Key: string;
  begin
    if (ASymbol.Name = '') or ASymbol.Name.Contains('.') and (ASymbol.Kind <> skUnit) then
      Exit;
    Key := LowerCase(ASymbol.Name);
    if not Seen.ContainsKey(Key) then
    begin
      Seen.Add(Key, ASymbol);
      List.Add(ASymbol);
    end;
  end;

var
  I: Integer;
  Item, Scope: TSymbol;
  Used: TUnitModel;
begin
  FModel := AContext.Model;
  FDepth := 0;
  Seen := TDictionary<string, TSymbol>.Create;
  List := TList<TSymbol>.Create;
  try
    for I := High(AContext.Locals) downto 0 do
      Add(AContext.Locals[I]);
    for I := High(AContext.Withs) downto 0 do
      for Item in Members(AContext, AContext.Withs[I]) do
        Add(Item);
    Scope := AContext.ClassSymbol;
    while (Scope <> nil) and (Scope.Kind <> skUnit) do
    begin
      for Item in Members(AContext, NewVal(vtInstance, Scope)) do
        Add(Item);
      Scope := Scope.Parent;
    end;
    for Item in FModel.Implementation_.Items do
      Add(Item);
    for Item in FModel.Interface_.Items do
      Add(Item);
    for Used in UsedUnits(FModel) do
    begin
      Add(Used.UnitSymbol);
      for Item in Used.Interface_.Items do
        Add(Item);
    end;
    Result := List.ToArray;
  finally
    List.Free;
    Seen.Free;
  end;
end;

end.
