{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// The declarations of one source file as symbols, built from the syntax tree.
unit BadgerMemory.Model;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections, BadgerMemory.Ast, BadgerMemory.Parser;

type
  TSymbolKind = (skUnit, skClass, skRecord, skInterface, skObject, skHelper, skEnum, skType, skEnumValue, skField,
    skProperty, skMethod, skConstructor, skDestructor, skRoutine, skOperator, skVar, skConst, skParam, skLocal,
    skTypeParam, skBuiltin);
  TVisibility = (visPublic, visPublished, visProtected, visStrictProtected, visPrivate, visStrictPrivate);
  TSymbolFlag = (sfClassMember, sfOverload, sfVirtual, sfOverride, sfAbstract, sfDeprecated, sfDefaultProperty,
    sfInterface, sfExternal, sfFunction, sfStrongAlias);
  TSymbolFlags = set of TSymbolFlag;

  TTypeForm = (tfNamed, tfArray, tfSet, tfPointer, tfClassOf, tfFile, tfProc, tfRange, tfInline);

  TSymbol = class;
  TUnitModel = class;

  TTypeRef = class
  public
    Form: TTypeForm;
    Name: string;               // tfNamed: the possibly dotted name; tfProc: "procedure" or "function"
    Args: TList<TTypeRef>;      // generic arguments
    Element: TTypeRef;          // element, pointee, class of, result of a procedural type
    Inline_: TSymbol;           // anonymous record, class or enumeration
    Line, Col, FileIndex: Integer;
    constructor Create(AForm: TTypeForm);
    destructor Destroy; override;
    function Text: string;
  end;

  TSymbol = class
  private
    FByName: TObjectDictionary<string, TList<TSymbol>>;
  public
    Name: string;
    Kind: TSymbolKind;
    Owner: TUnitModel;
    Parent: TSymbol;
    Members: TList<TSymbol>;    // in the order of the source; not owned
    TypeRef: TTypeRef;          // declared type, result type or aliased type
    Ancestors: TList<TTypeRef>;
    HelperFor: TTypeRef;
    GenericParams: TArray<string>;
    Constraint: TTypeRef;       // of a type parameter
    Signature: string;
    Flags: TSymbolFlags;
    Visibility: TVisibility;
    // Position of the name in the declaration.
    Line, Col, FileIndex: Integer;
    StartLine, EndLine: Integer;
    // Position of the implementation of a routine; 0 if there is none.
    ImplLine, ImplCol, ImplFileIndex, ImplEndLine: Integer;
    Node: TNode;                // declaring node; nil after the tree was released
    Body: TNode;                // implementing routine node
    destructor Destroy; override;
    procedure AddMember(ASymbol: TSymbol);
    procedure RemoveMember(ASymbol: TSymbol);
    function FindMember(const AName: string): TSymbol;
    function MembersNamed(const AName: string): TList<TSymbol>;
    function IsType: Boolean;
    function IsRoutine: Boolean;
    function QualifiedName: string;
    function ParamCount: Integer;
    function RequiredParamCount: Integer;
  end;

  TScope = class
  private
    FByName: TObjectDictionary<string, TList<TSymbol>>;
  public
    Items: TList<TSymbol>;
    constructor Create;
    destructor Destroy; override;
    procedure Add(ASymbol: TSymbol);
    procedure Remove(ASymbol: TSymbol);
    function Find(const AName: string): TSymbol;
    function Named(const AName: string): TList<TSymbol>;
  end;

  TUnitModel = class
  private
    FSymbols: TObjectList<TSymbol>;
    FTypeRefs: TObjectList<TTypeRef>;
    FNodeRefs: TDictionary<TNode, TTypeRef>;
    FParsed: TParseResult;
  public
    FileName: string;
    Name: string;
    UnitSymbol: TSymbol;
    Interface_: TScope;
    Implementation_: TScope;
    UsesInterface: TArray<string>;
    UsesImplementation: TArray<string>;
    Files: TArray<string>;
    IsFpc: Boolean;
    constructor Create(AParsed: TParseResult; const AFileName: string);
    destructor Destroy; override;
    // Frees the syntax tree and tokens; the symbols stay.
    procedure ReleaseTree;
    function NewSymbol(AKind: TSymbolKind; const AName: string; ANode: TNode; AParent: TSymbol): TSymbol;
    function NewTypeRef(AForm: TTypeForm): TTypeRef;
    // Removes a symbol that turned out to repeat another, with its members.
    procedure Discard(ASymbol: TSymbol);
    function FileOf(AIndex: Integer): string;
    // The type reference of a node of this tree, built once.
    function RefOfNode(ANode: TNode; AOwner: TSymbol): TTypeRef;
    // A type declared inside a routine, built once. It becomes a member of the routine.
    function LocalType(ANode: TNode; ARoutine: TSymbol): TSymbol;
    property Parsed: TParseResult read FParsed;
    property Symbols: TObjectList<TSymbol> read FSymbols;
  end;

const
  KindNames: array[TSymbolKind] of string = ('unit', 'class', 'record', 'interface', 'object', 'helper', 'enum',
    'type', 'enum value', 'field', 'property', 'method', 'constructor', 'destructor', 'routine', 'operator',
    'var', 'const', 'parameter', 'local', 'type parameter', 'intrinsic');

// Builds the type reference of a type node; anonymous types get their members below AOwner.
function BuildTypeRef(AModel: TUnitModel; ANode: TNode; AOwner: TSymbol): TTypeRef;
// Declaration of a local variable, constant or parameter node for scopes inside routines.
function RoutineSignature(ARoutine: TNode): string;

implementation

uses
  System.StrUtils;

type
  TBuilder = class
  private
    FModel: TUnitModel;
    FInInterface: Boolean;
    FLastTypeRef: TTypeRef;
    FDocs: TDictionary<Integer, string>;
    procedure Declarations(ANode: TNode; AParent: TSymbol);
    procedure TypeDecl(ANode: TNode; AParent: TSymbol);
    procedure Members(AType: TSymbol; ANode: TNode);
    function Routine(ANode: TNode; AParent: TSymbol): TSymbol;
    procedure Implement(ANode: TNode);
    procedure Value(ANode: TNode; AKind: TSymbolKind; AParent: TSymbol);
    procedure Publish(ASymbol: TSymbol; AParent: TSymbol);
    procedure DropForward(ASymbol: TSymbol; AParent: TSymbol);
    function FindType(const AName: string): TSymbol;
  public
    constructor Create(AModel: TUnitModel);
    destructor Destroy; override;
    procedure Run;
  end;

{ TTypeRef }

constructor TTypeRef.Create(AForm: TTypeForm);
begin
  inherited Create;
  Form := AForm;
end;

destructor TTypeRef.Destroy;
begin
  Args.Free;
  inherited;
end;

function TTypeRef.Text: string;
var
  I: Integer;
begin
  case Form of
    tfNamed:
      begin
        Result := Name;
        if Args <> nil then
        begin
          Result := Result + '<';
          for I := 0 to Args.Count - 1 do
          begin
            if I > 0 then
              Result := Result + ', ';
            Result := Result + Args[I].Text;
          end;
          Result := Result + '>';
        end;
      end;
    tfArray:
      if Element = nil then
        Result := 'array of const'
      else
        Result := 'array of ' + Element.Text;
    tfSet:
      Result := 'set of ' + Element.Text;
    tfPointer:
      Result := '^' + Element.Text;
    tfClassOf:
      Result := 'class of ' + Element.Text;
    tfFile:
      Result := 'file';
    tfProc:
      Result := Name;
  else
    Result := Name;
  end;
end;

{ TSymbol }

destructor TSymbol.Destroy;
begin
  Members.Free;
  Ancestors.Free;
  FByName.Free;
  inherited;
end;

procedure TSymbol.AddMember(ASymbol: TSymbol);
var
  List: TList<TSymbol>;
  Key: string;
begin
  if Members = nil then
  begin
    Members := TList<TSymbol>.Create;
    FByName := TObjectDictionary<string, TList<TSymbol>>.Create([doOwnsValues]);
  end;
  Members.Add(ASymbol);
  Key := LowerCase(ASymbol.Name);
  if not FByName.TryGetValue(Key, List) then
  begin
    List := TList<TSymbol>.Create;
    FByName.Add(Key, List);
  end;
  List.Add(ASymbol);
end;

procedure TSymbol.RemoveMember(ASymbol: TSymbol);
var
  List: TList<TSymbol>;
begin
  if Members = nil then
    Exit;
  Members.Remove(ASymbol);
  if FByName.TryGetValue(LowerCase(ASymbol.Name), List) then
  begin
    List.Remove(ASymbol);
    if List.Count = 0 then
      FByName.Remove(LowerCase(ASymbol.Name));
  end;
end;

function TSymbol.MembersNamed(const AName: string): TList<TSymbol>;
begin
  if (FByName = nil) or not FByName.TryGetValue(LowerCase(AName), Result) then
    Result := nil;
end;

function TSymbol.FindMember(const AName: string): TSymbol;
var
  List: TList<TSymbol>;
begin
  List := MembersNamed(AName);
  if List = nil then
    Result := nil
  else
    Result := List[0];
end;

function TSymbol.IsType: Boolean;
begin
  Result := Kind in [skClass, skRecord, skInterface, skObject, skHelper, skEnum, skType, skTypeParam];
end;

function TSymbol.IsRoutine: Boolean;
begin
  Result := Kind in [skMethod, skConstructor, skDestructor, skRoutine, skOperator];
end;

function TSymbol.QualifiedName: string;
var
  Item: TSymbol;
begin
  Result := Name;
  Item := Parent;
  while (Item <> nil) and (Item.Kind <> skUnit) do
  begin
    if Item.Name <> '' then
      Result := Item.Name + '.' + Result;
    Item := Item.Parent;
  end;
end;

function TSymbol.ParamCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  if Members <> nil then
    for I := 0 to Members.Count - 1 do
      if Members[I].Kind = skParam then
        Inc(Result);
end;

function TSymbol.RequiredParamCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  if Members <> nil then
    for I := 0 to Members.Count - 1 do
      if (Members[I].Kind = skParam) and not (sfDefaultProperty in Members[I].Flags) then
        Inc(Result);
end;

{ TScope }

constructor TScope.Create;
begin
  inherited Create;
  Items := TList<TSymbol>.Create;
  FByName := TObjectDictionary<string, TList<TSymbol>>.Create([doOwnsValues]);
end;

destructor TScope.Destroy;
begin
  FByName.Free;
  Items.Free;
  inherited;
end;

procedure TScope.Add(ASymbol: TSymbol);
var
  List: TList<TSymbol>;
  Key: string;
begin
  Items.Add(ASymbol);
  Key := LowerCase(ASymbol.Name);
  if not FByName.TryGetValue(Key, List) then
  begin
    List := TList<TSymbol>.Create;
    FByName.Add(Key, List);
  end;
  List.Add(ASymbol);
end;

procedure TScope.Remove(ASymbol: TSymbol);
var
  List: TList<TSymbol>;
begin
  Items.Remove(ASymbol);
  if FByName.TryGetValue(LowerCase(ASymbol.Name), List) then
  begin
    List.Remove(ASymbol);
    if List.Count = 0 then
      FByName.Remove(LowerCase(ASymbol.Name));
  end;
end;

function TScope.Named(const AName: string): TList<TSymbol>;
begin
  if not FByName.TryGetValue(LowerCase(AName), Result) then
    Result := nil;
end;

function TScope.Find(const AName: string): TSymbol;
var
  List: TList<TSymbol>;
begin
  List := Named(AName);
  if List = nil then
    Result := nil
  else
    Result := List[0];
end;

{ TUnitModel }

constructor TUnitModel.Create(AParsed: TParseResult; const AFileName: string);
var
  Builder: TBuilder;
begin
  inherited Create;
  FParsed := AParsed;
  FileName := AFileName;
  FSymbols := TObjectList<TSymbol>.Create(True);
  FTypeRefs := TObjectList<TTypeRef>.Create(True);
  Interface_ := TScope.Create;
  Implementation_ := TScope.Create;
  Files := AParsed.Source.Files.ToStringArray;
  IsFpc := Ord(AParsed.Source.Dialect) = 1;
  Name := AParsed.Root.Name;
  if (Name = '') or (AParsed.Root.Kind = nkFragment) then
    Name := ChangeFileExt(ExtractFileName(AFileName), '');
  UnitSymbol := NewSymbol(skUnit, Name, AParsed.Root, nil);
  Builder := TBuilder.Create(Self);
  try
    Builder.Run;
  finally
    Builder.Free;
  end;
end;

function TUnitModel.RefOfNode(ANode: TNode; AOwner: TSymbol): TTypeRef;
begin
  if ANode = nil then
    Exit(nil);
  if FNodeRefs = nil then
    FNodeRefs := TDictionary<TNode, TTypeRef>.Create;
  if not FNodeRefs.TryGetValue(ANode, Result) then
  begin
    Result := BuildTypeRef(Self, ANode, AOwner);
    FNodeRefs.Add(ANode, Result);
  end;
end;

function TUnitModel.LocalType(ANode: TNode; ARoutine: TSymbol): TSymbol;
var
  Builder: TBuilder;
begin
  for Result in FSymbols do
    if Result.Node = ANode then
      Exit;
  Builder := TBuilder.Create(Self);
  try
    Builder.TypeDecl(ANode, ARoutine);
  finally
    Builder.Free;
  end;
  Result := nil;
  for var I := FSymbols.Count - 1 downto 0 do
    if FSymbols[I].Node = ANode then
      Exit(FSymbols[I]);
end;

destructor TUnitModel.Destroy;
begin
  FNodeRefs.Free;
  FParsed.Free;
  Implementation_.Free;
  Interface_.Free;
  FSymbols.Free;
  FTypeRefs.Free;
  inherited;
end;

procedure TUnitModel.ReleaseTree;
var
  Item: TSymbol;
begin
  for Item in FSymbols do
  begin
    Item.Node := nil;
    Item.Body := nil;
  end;
  FreeAndNil(FParsed);
end;

function TUnitModel.NewSymbol(AKind: TSymbolKind; const AName: string; ANode: TNode; AParent: TSymbol): TSymbol;
begin
  Result := TSymbol.Create;
  FSymbols.Add(Result);
  Result.Kind := AKind;
  Result.Name := AName;
  Result.Owner := Self;
  Result.Parent := AParent;
  Result.Node := ANode;
  if ANode <> nil then
  begin
    Result.Line := ANode.Line;
    Result.Col := ANode.Col;
    Result.FileIndex := ANode.FileIndex;
    Result.StartLine := ANode.StartLine;
    Result.EndLine := ANode.EndLine;
  end;
end;

procedure TUnitModel.Discard(ASymbol: TSymbol);
begin
  if ASymbol.Members <> nil then
    while ASymbol.Members.Count > 0 do
    begin
      var Member := ASymbol.Members.Last;
      ASymbol.RemoveMember(Member);
      Discard(Member);
    end;
  FSymbols.Remove(ASymbol);
end;

function TUnitModel.NewTypeRef(AForm: TTypeForm): TTypeRef;
begin
  Result := TTypeRef.Create(AForm);
  FTypeRefs.Add(Result);
end;

function TUnitModel.FileOf(AIndex: Integer): string;
begin
  if (AIndex >= 0) and (AIndex <= High(Files)) then
    Result := Files[AIndex]
  else
    Result := FileName;
end;

{ Type references }

function ParameterText(AParams: TNode): string;
var
  I, J: Integer;
  Param, Child: TNode;
  Modifier, TypeText, DefaultText: string;
begin
  Result := '';
  for I := 0 to AParams.Count - 1 do
  begin
    Param := AParams[I];
    if Param.Kind <> nkParam then
      Continue;
    Modifier := '';
    TypeText := '';
    DefaultText := '';
    for J := 0 to Param.Count - 1 do
    begin
      Child := Param[J];
      if Child.Kind = nkDirective then
        Modifier := Child.Name + ' '
      else if Child.Kind = nkTypeAlias then
        TypeText := ': ' + Child.Name
      else if (TypeText = '') and (J <= 1) then
        TypeText := ': ' + NodeText(Child)
      else
        DefaultText := ' = ' + NodeText(Child);
    end;
    if Result <> '' then
      Result := Result + '; ';
    Result := Result + Modifier + Param.Name + TypeText + DefaultText;
  end;
end;

function RoutineSignature(ARoutine: TNode): string;
var
  I, J: Integer;
  Child: TNode;
  Prefix, Kind, Generic, Params, ResultText: string;
begin
  Prefix := '';
  Kind := '';
  Generic := '';
  Params := '';
  ResultText := '';
  for I := 0 to ARoutine.Count - 1 do
  begin
    Child := ARoutine[I];
    case Child.Kind of
      nkDirective:
        if Kind = '' then
          if Child.Name = 'class' then
            Prefix := 'class '
          else
            Kind := Child.Name;
      nkGenericParams:
        begin
          Generic := '';
          for J := 0 to Child.Count - 1 do
            Generic := Generic + IfThen(J > 0, ', ') + Child[J].Name;
          Generic := '<' + Generic + '>';
        end;
      nkParams:
        Params := '(' + ParameterText(Child) + ')';
      nkResult:
        if Child.Count > 0 then
          ResultText := ': ' + NodeText(Child[Child.Count - 1]);
    end;
  end;
  if ARoutine.Kind = nkAnonymousMethod then
    Kind := ARoutine.Name;
  Result := Prefix + Kind + ' ' + ARoutine.Name + Generic + Params + ResultText;
end;

function BuildTypeRef(AModel: TUnitModel; ANode: TNode; AOwner: TSymbol): TTypeRef;
var
  I: Integer;
  Anonymous: TSymbol;
  Builder: TBuilder;
begin
  if ANode = nil then
    Exit(nil);
  case ANode.Kind of
    nkTypeName, nkStringType, nkIdentifier:
      begin
        Result := AModel.NewTypeRef(tfNamed);
        Result.Name := ANode.Name;
        if (ANode.Kind = nkTypeName) and (ANode.Count > 0) then
        begin
          Result.Args := TList<TTypeRef>.Create;
          for I := 0 to ANode.Count - 1 do
            Result.Args.Add(BuildTypeRef(AModel, ANode[I], AOwner));
        end;
      end;
    nkArrayType, nkOpenArrayOfConst:
      begin
        Result := AModel.NewTypeRef(tfArray);
        if (ANode.Kind = nkArrayType) and (ANode.Count > 0) then
          Result.Element := BuildTypeRef(AModel, ANode[0], AOwner);
      end;
    nkSetType:
      begin
        Result := AModel.NewTypeRef(tfSet);
        Result.Element := BuildTypeRef(AModel, ANode[0], AOwner);
      end;
    nkPointerType:
      begin
        Result := AModel.NewTypeRef(tfPointer);
        Result.Element := BuildTypeRef(AModel, ANode[0], AOwner);
      end;
    nkClassOfType:
      begin
        Result := AModel.NewTypeRef(tfClassOf);
        Result.Element := BuildTypeRef(AModel, ANode[0], AOwner);
      end;
    nkFileType:
      Result := AModel.NewTypeRef(tfFile);
    nkProcType:
      begin
        Result := AModel.NewTypeRef(tfProc);
        Result.Name := ANode.Name;
        for I := 0 to ANode.Count - 1 do
          if (ANode[I].Kind = nkResult) and (ANode[I].Count > 0) then
            Result.Element := BuildTypeRef(AModel, ANode[I][ANode[I].Count - 1], AOwner);
      end;
    nkSubrangeType:
      begin
        Result := AModel.NewTypeRef(tfRange);
        Result.Name := NodeText(ANode);
      end;
    nkClassType, nkRecordType, nkInterfaceType, nkDispinterfaceType, nkObjectType, nkEnumType, nkHelperType:
      begin
        Result := AModel.NewTypeRef(tfInline);
        Anonymous := AModel.NewSymbol(skRecord, '', ANode, AOwner);
        if ANode.Kind = nkEnumType then
          Anonymous.Kind := skEnum
        else if ANode.Kind = nkClassType then
          Anonymous.Kind := skClass;
        Result.Name := NodeText(ANode);
        Result.Inline_ := Anonymous;
        Builder := TBuilder.Create(AModel);
        try
          Builder.Members(Anonymous, ANode);
        finally
          Builder.Free;
        end;
      end;
  else
    Result := AModel.NewTypeRef(tfRange);
    Result.Name := NodeText(ANode);
  end;
  Result.Line := ANode.Line;
  Result.Col := ANode.Col;
  Result.FileIndex := ANode.FileIndex;
end;

{ TBuilder }

constructor TBuilder.Create(AModel: TUnitModel);
begin
  inherited Create;
  FModel := AModel;
  FDocs := TDictionary<Integer, string>.Create;
end;

destructor TBuilder.Destroy;
begin
  FDocs.Free;
  inherited;
end;

procedure TBuilder.Run;
var
  Root, Child: TNode;
  I, J: Integer;

  function UsedNames(ANode: TNode): TArray<string>;
  var
    K: Integer;
  begin
    SetLength(Result, ANode.Count);
    for K := 0 to ANode.Count - 1 do
      Result[K] := ANode[K].Name;
  end;

begin
  Root := FModel.Parsed.Root;
  for I := 0 to Root.Count - 1 do
  begin
    Child := Root[I];
    case Child.Kind of
      nkInterfaceSection:
        begin
          FInInterface := True;
          for J := 0 to Child.Count - 1 do
            if Child[J].Kind = nkUses then
              FModel.UsesInterface := UsedNames(Child[J]);
          Declarations(Child, FModel.UnitSymbol);
          FInInterface := False;
        end;
      nkImplementationSection:
        begin
          for J := 0 to Child.Count - 1 do
            if Child[J].Kind = nkUses then
              FModel.UsesImplementation := UsedNames(Child[J]);
          Declarations(Child, FModel.UnitSymbol);
        end;
      nkUses:
        FModel.UsesImplementation := UsedNames(Child);
    end;
  end;
  // Programs, libraries and include files declare at the top level.
  if Root.Kind <> nkUnit then
    Declarations(Root, FModel.UnitSymbol);
end;

// Makes a symbol visible in its parent: a scope of the unit or the members of a type or routine.
procedure TBuilder.Publish(ASymbol: TSymbol; AParent: TSymbol);
begin
  if (AParent = nil) or (AParent.Kind = skUnit) then
  begin
    if FInInterface then
    begin
      Include(ASymbol.Flags, sfInterface);
      FModel.Interface_.Add(ASymbol);
    end
    else
      FModel.Implementation_.Add(ASymbol);
  end
  else
    AParent.AddMember(ASymbol);
end;

// "TFoo = class;" only announces the type; the complete declaration replaces it.
procedure TBuilder.DropForward(ASymbol: TSymbol; AParent: TSymbol);
var
  Item, Found: TSymbol;
  List: TList<TSymbol>;
begin
  if (AParent = nil) or (AParent.Kind = skUnit) then
  begin
    List := FModel.Interface_.Named(ASymbol.Name);
    if not FInInterface then
      if List = nil then
        List := FModel.Implementation_.Named(ASymbol.Name);
  end
  else
    List := AParent.MembersNamed(ASymbol.Name);
  if List = nil then
    Exit;
  Found := nil;
  for Item in List do
    if (Item <> ASymbol) and (Item.Kind in [skClass, skInterface]) and (Item.Members = nil) and
      (Item.Ancestors = nil) and (Length(Item.GenericParams) = Length(ASymbol.GenericParams)) then
      Found := Item;
  if Found = nil then
    Exit;
  if (AParent = nil) or (AParent.Kind = skUnit) then
  begin
    FModel.Interface_.Remove(Found);
    FModel.Implementation_.Remove(Found);
  end
  else
    AParent.RemoveMember(Found);
  FModel.Discard(Found);
end;

procedure TBuilder.Declarations(ANode: TNode; AParent: TSymbol);
var
  I, J: Integer;
  Child: TNode;
begin
  for I := 0 to ANode.Count - 1 do
  begin
    Child := ANode[I];
    case Child.Kind of
      nkTypeSection:
        for J := 0 to Child.Count - 1 do
          if Child[J].Kind = nkTypeDecl then
            TypeDecl(Child[J], AParent);
      nkConstSection, nkResourceStrings:
        for J := 0 to Child.Count - 1 do
          if Child[J].Kind = nkConstDecl then
            Value(Child[J], skConst, AParent);
      nkVarSection, nkThreadVarSection:
        for J := 0 to Child.Count - 1 do
          if Child[J].Kind = nkVarDecl then
            Value(Child[J], skVar, AParent);
      nkRoutine:
        if (not FInInterface) and ((AParent = nil) or (AParent.Kind = skUnit)) then
          Implement(Child)
        else
          Publish(Routine(Child, AParent), AParent);
    end;
  end;
end;

procedure TBuilder.Value(ANode: TNode; AKind: TSymbolKind; AParent: TSymbol);
var
  Symbol: TSymbol;
begin
  Symbol := FModel.NewSymbol(AKind, ANode.Name, ANode, AParent);
  if (ANode.Count > 0) and (ANode[0].Kind = nkTypeAlias) then
    Symbol.TypeRef := FLastTypeRef
  else if (ANode.Count > 0) and ((AKind <> skConst) or (ANode.Count > 1)) and (ANode[0].Kind <> nkDirective) then
  begin
    Symbol.TypeRef := BuildTypeRef(FModel, ANode[0], Symbol);
    FLastTypeRef := Symbol.TypeRef;
  end;
  Symbol.Signature := Symbol.Name;
  if Symbol.TypeRef <> nil then
    Symbol.Signature := Symbol.Signature + ': ' + Symbol.TypeRef.Text;
  if (AKind = skConst) and (ANode.Count > 0) then
    Symbol.Signature := Symbol.Signature + ' = ' + Copy(NodeText(ANode[ANode.Count - 1]), 1, 120);
  // An untyped constant takes the type of its value.
  if (AKind = skConst) and (Symbol.TypeRef = nil) and (ANode.Count > 0) then
  begin
    var Literal := ANode[ANode.Count - 1];
    if Literal.Kind in [nkString, nkNumber] then
    begin
      Symbol.TypeRef := FModel.NewTypeRef(tfNamed);
      if Literal.Kind = nkString then
        Symbol.TypeRef.Name := 'string'
      else if Literal.Name.Contains('.') then
        Symbol.TypeRef.Name := 'Double'
      else
        Symbol.TypeRef.Name := 'Integer';
    end;
  end;
  if ANode.HasDirective('deprecated') then
    Include(Symbol.Flags, sfDeprecated);
  Publish(Symbol, AParent);
end;

procedure TBuilder.TypeDecl(ANode: TNode; AParent: TSymbol);
var
  Symbol, Parameter: TSymbol;
  TypeNode, Child: TNode;
  I, J: Integer;
  Generics: TNode;
begin
  TypeNode := nil;
  Generics := nil;
  for I := 0 to ANode.Count - 1 do
  begin
    Child := ANode[I];
    if Child.Kind = nkGenericParams then
      Generics := Child
    else if (TypeNode = nil) and not (Child.Kind in [nkDirective, nkAttribute]) then
      TypeNode := Child;
  end;
  Symbol := FModel.NewSymbol(skType, ANode.Name, ANode, AParent);
  if ANode.HasDirective('type') then
    Include(Symbol.Flags, sfStrongAlias);
  if ANode.HasDirective('deprecated') then
    Include(Symbol.Flags, sfDeprecated);
  if Generics <> nil then
  begin
    SetLength(Symbol.GenericParams, Generics.Count);
    for J := 0 to Generics.Count - 1 do
    begin
      Symbol.GenericParams[J] := Generics[J].Name;
      Parameter := FModel.NewSymbol(skTypeParam, Generics[J].Name, Generics[J], Symbol);
      for I := 0 to Generics[J].Count - 1 do
        if (Generics[J][I].Kind = nkConstraint) and (Generics[J][I].Count > 0) then
          Parameter.Constraint := BuildTypeRef(FModel, Generics[J][I][0], Symbol);
      Symbol.AddMember(Parameter);
    end;
  end;
  if TypeNode <> nil then
  begin
    case TypeNode.Kind of
      nkClassType:
        Symbol.Kind := skClass;
      nkRecordType:
        Symbol.Kind := skRecord;
      nkInterfaceType, nkDispinterfaceType:
        Symbol.Kind := skInterface;
      nkObjectType:
        Symbol.Kind := skObject;
      nkHelperType:
        Symbol.Kind := skHelper;
      nkEnumType:
        Symbol.Kind := skEnum;
    end;
    Symbol.Signature := ANode.Name;
    if Symbol.GenericParams <> nil then
      Symbol.Signature := Symbol.Signature + '<' + string.Join(', ', Symbol.GenericParams) + '>';
    if Symbol.Kind = skType then
    begin
      Symbol.TypeRef := BuildTypeRef(FModel, TypeNode, Symbol);
      Symbol.Signature := Symbol.Signature + ' = ' + Copy(Symbol.TypeRef.Text, 1, 160);
    end
    else
    begin
      Symbol.Signature := Symbol.Signature + ' = ' + KindNames[Symbol.Kind];
      // Published before the members, so that they can refer to the type.
      if TypeNode.Count > 0 then
        DropForward(Symbol, AParent);
      Publish(Symbol, AParent);
      Members(Symbol, TypeNode);
      if (Symbol.Kind <> skEnum) and (Symbol.Ancestors <> nil) then
        Symbol.Signature := Symbol.Signature + '(' + Symbol.Ancestors[0].Text + ')';
      if (Symbol.HelperFor <> nil) then
        Symbol.Signature := Symbol.Signature + ' for ' + Symbol.HelperFor.Text;
      // The values of an enumeration are known without the name of the type.
      if (Symbol.Kind = skEnum) and (Symbol.Members <> nil) and not TypeNode.HasDirective('scoped') then
        for I := 0 to Symbol.Members.Count - 1 do
          if Symbol.Members[I].Kind = skEnumValue then
            if (AParent <> nil) and (AParent.Kind <> skUnit) then
              // Of a nested enumeration they are names of the surrounding type.
              AParent.AddMember(Symbol.Members[I])
            else if FInInterface then
              FModel.Interface_.Add(Symbol.Members[I])
            else
              FModel.Implementation_.Add(Symbol.Members[I]);
      Exit;
    end;
  end;
  Publish(Symbol, AParent);
end;

procedure TBuilder.Members(AType: TSymbol; ANode: TNode);
var
  I, J, K: Integer;
  Child: TNode;
  Visibility: TVisibility;
  Symbol: TSymbol;

  procedure Field(AFieldNode: TNode);
  var
    Item: TSymbol;
  begin
    Item := FModel.NewSymbol(skField, AFieldNode.Name, AFieldNode, AType);
    Item.Visibility := Visibility;
    if (AFieldNode.Count > 0) and (AFieldNode[0].Kind = nkTypeAlias) then
      Item.TypeRef := FLastTypeRef
    else if AFieldNode.Count > 0 then
    begin
      Item.TypeRef := BuildTypeRef(FModel, AFieldNode[0], Item);
      FLastTypeRef := Item.TypeRef;
    end;
    Item.Signature := Item.Name;
    if Item.TypeRef <> nil then
      Item.Signature := Item.Signature + ': ' + Item.TypeRef.Text;
    AType.AddMember(Item);
  end;

  procedure Variant(APart: TNode);
  var
    M, N: Integer;
  begin
    for M := 0 to APart.Count - 1 do
      if APart[M].Kind = nkField then
        Field(APart[M])
      else if APart[M].Kind = nkVariantBranch then
        for N := 0 to APart[M].Count - 1 do
          if APart[M][N].Kind = nkField then
            Field(APart[M][N])
          else if APart[M][N].Kind = nkVariantPart then
            Variant(APart[M][N]);
  end;

begin
  // Members before the first visibility word are public; in a class of a form they are published.
  Visibility := visPublic;
  if ANode.Kind = nkEnumType then
  begin
    for I := 0 to ANode.Count - 1 do
      if ANode[I].Kind = nkEnumElement then
      begin
        Symbol := FModel.NewSymbol(skEnumValue, ANode[I].Name, ANode[I], AType);
        Symbol.Signature := Symbol.Name;
        AType.AddMember(Symbol);
      end;
    Exit;
  end;
  for I := 0 to ANode.Count - 1 do
  begin
    Child := ANode[I];
    case Child.Kind of
      nkAncestors:
        begin
          if AType.Ancestors = nil then
            AType.Ancestors := TList<TTypeRef>.Create;
          for J := 0 to Child.Count - 1 do
            AType.Ancestors.Add(BuildTypeRef(FModel, Child[J], AType.Parent));
        end;
      // "for string" is a node of its own kind.
      nkTypeName, nkStringType:
        AType.HelperFor := BuildTypeRef(FModel, Child, AType.Parent);
      nkVisibility:
        if Child.Name = 'public' then
          Visibility := visPublic
        else if Child.Name = 'published' then
          Visibility := visPublished
        else if Child.Name = 'protected' then
          Visibility := visProtected
        else if Child.Name = 'private' then
          Visibility := visPrivate
        else if Child.Name = 'strict private' then
          Visibility := visStrictPrivate
        else if Child.Name = 'strict protected' then
          Visibility := visStrictProtected;
      nkField:
        Field(Child);
      nkVariantPart:
        Variant(Child);
      nkRoutine:
        begin
          Symbol := Routine(Child, AType);
          Symbol.Visibility := Visibility;
          AType.AddMember(Symbol);
        end;
      nkProperty:
        begin
          Symbol := FModel.NewSymbol(skProperty, Child.Name, Child, AType);
          Symbol.Visibility := Visibility;
          Symbol.Signature := 'property ' + Child.Name;
          for J := 0 to Child.Count - 1 do
            case Child[J].Kind of
              nkDirective:
                if Child[J].Name = 'class' then
                  Include(Symbol.Flags, sfClassMember);
              nkParams:
                begin
                  Symbol.Signature := Symbol.Signature + '[' + ParameterText(Child[J]) + ']';
                  for K := 0 to Child[J].Count - 1 do
                    if Child[J][K].Kind = nkParam then
                    begin
                      var Index := FModel.NewSymbol(skParam, Child[J][K].Name, Child[J][K], Symbol);
                      Symbol.AddMember(Index);
                    end;
                end;
              nkSpecifier:
                if Child[J].Name = 'default array' then
                  Include(Symbol.Flags, sfDefaultProperty);
            else
              if Symbol.TypeRef = nil then
              begin
                Symbol.TypeRef := BuildTypeRef(FModel, Child[J], Symbol);
                Symbol.Signature := Symbol.Signature + ': ' + Symbol.TypeRef.Text;
              end;
            end;
          AType.AddMember(Symbol);
        end;
      nkConstSection, nkResourceStrings:
        for J := 0 to Child.Count - 1 do
          if Child[J].Kind = nkConstDecl then
          begin
            Value(Child[J], skConst, AType);
            AType.Members.Last.Visibility := Visibility;
          end;
      nkTypeSection:
        for J := 0 to Child.Count - 1 do
          if Child[J].Kind = nkTypeDecl then
          begin
            TypeDecl(Child[J], AType);
            AType.Members.Last.Visibility := Visibility;
          end;
    end;
  end;
end;

// The symbol of a routine heading with its parameters as members. The caller publishes it.
function TBuilder.Routine(ANode: TNode; AParent: TSymbol): TSymbol;
var
  I, J, K: Integer;
  Child, Param: TNode;
  Item: TSymbol;
  Kind: string;
begin
  Kind := '';
  Result := FModel.NewSymbol(skRoutine, ANode.Name, ANode, AParent);
  Result.Signature := RoutineSignature(ANode);
  for I := 0 to ANode.Count - 1 do
  begin
    Child := ANode[I];
    case Child.Kind of
      nkDirective:
        if (Child.Name = 'class') and (Kind = '') then
          Include(Result.Flags, sfClassMember)
        else if Kind = '' then
          Kind := Child.Name
        else if Child.Name = 'overload' then
          Include(Result.Flags, sfOverload)
        else if (Child.Name = 'virtual') or (Child.Name = 'dynamic') then
          Include(Result.Flags, sfVirtual)
        else if (Child.Name = 'override') or (Child.Name = 'message') then
          Include(Result.Flags, sfOverride)
        else if Child.Name = 'abstract' then
          Include(Result.Flags, sfAbstract)
        else if Child.Name = 'deprecated' then
          Include(Result.Flags, sfDeprecated)
        else if Child.Name = 'external' then
          Include(Result.Flags, sfExternal);
      nkGenericParams:
        begin
          SetLength(Result.GenericParams, Child.Count);
          for J := 0 to Child.Count - 1 do
          begin
            Result.GenericParams[J] := Child[J].Name;
            Result.AddMember(FModel.NewSymbol(skTypeParam, Child[J].Name, Child[J], Result));
          end;
        end;
      nkParams:
        for J := 0 to Child.Count - 1 do
        begin
          Param := Child[J];
          if Param.Kind <> nkParam then
            Continue;
          Item := FModel.NewSymbol(skParam, Param.Name, Param, Result);
          Item.Signature := Param.Name;
          for K := 0 to Param.Count - 1 do
            if Param[K].Kind = nkTypeAlias then
              Item.TypeRef := FLastTypeRef
            else if Param[K].Kind = nkDirective then
              Item.Signature := Param[K].Name + ' ' + Item.Signature
            else if Item.TypeRef = nil then
            begin
              Item.TypeRef := BuildTypeRef(FModel, Param[K], Item);
              FLastTypeRef := Item.TypeRef;
            end
            else
              // A default value; the parameter is optional.
              Include(Item.Flags, sfDefaultProperty);
          if Item.TypeRef <> nil then
            Item.Signature := Item.Signature + ': ' + Item.TypeRef.Text;
          Result.AddMember(Item);
        end;
      nkResult:
        if Child.Count > 0 then
        begin
          Result.TypeRef := BuildTypeRef(FModel, Child[Child.Count - 1], Result);
          Include(Result.Flags, sfFunction);
        end;
    end;
  end;
  if Kind = 'constructor' then
    Result.Kind := skConstructor
  else if Kind = 'destructor' then
    Result.Kind := skDestructor
  else if Kind = 'operator' then
    Result.Kind := skOperator
  else if (AParent <> nil) and AParent.IsType then
    Result.Kind := skMethod;
end;

function TBuilder.FindType(const AName: string): TSymbol;
var
  Parts: TArray<string>;
  I: Integer;
begin
  Parts := AName.Split(['.']);
  Result := FModel.Implementation_.Find(Parts[0]);
  if (Result = nil) or not Result.IsType then
    Result := FModel.Interface_.Find(Parts[0]);
  I := 1;
  while (Result <> nil) and (I <= High(Parts)) do
  begin
    Result := Result.FindMember(Parts[I]);
    Inc(I);
  end;
  if (Result <> nil) and not Result.IsType then
    Result := nil;
end;

// With AQualified, "Unit.TName" and "TName" count as the same type.
function SameParameters(ALeft, ARight: TSymbol; AQualified: Boolean = False): Boolean;
var
  I: Integer;
  L, R: TList<TSymbol>;

  function Params(ASymbol: TSymbol): TList<TSymbol>;
  var
    Item: TSymbol;
  begin
    Result := TList<TSymbol>.Create;
    if ASymbol.Members <> nil then
      for Item in ASymbol.Members do
        if Item.Kind = skParam then
          Result.Add(Item);
  end;

begin
  L := Params(ALeft);
  R := Params(ARight);
  try
    Result := L.Count = R.Count;
    if Result then
      for I := 0 to L.Count - 1 do
        if (L[I].TypeRef <> nil) and (R[I].TypeRef <> nil) and not SameText(L[I].TypeRef.Text, R[I].TypeRef.Text) and
          not (AQualified and (EndsText('.' + L[I].TypeRef.Text, R[I].TypeRef.Text) or
          EndsText('.' + R[I].TypeRef.Text, L[I].TypeRef.Text))) then
          Exit(False);
  finally
    L.Free;
    R.Free;
  end;
end;

// Joins the implementation of a routine with its declaration.
procedure TBuilder.Implement(ANode: TNode);
var
  Symbol, Owner, Candidate, Found: TSymbol;
  List: TList<TSymbol>;
  Name: string;
  Position: Integer;
  Required: Boolean;
begin
  Name := ANode.Name;
  Position := Name.LastIndexOf('.');
  Owner := nil;
  if Position > 0 then
  begin
    Owner := FindType(Name.Substring(0, Position));
    Name := Name.Substring(Position + 1);
  end;
  if Owner <> nil then
    Symbol := Routine(ANode, Owner)
  else
    Symbol := Routine(ANode, FModel.UnitSymbol);
  Symbol.Name := Name;
  if Owner <> nil then
    List := Owner.MembersNamed(Name)
  else if Position < 0 then
  begin
    List := FModel.Interface_.Named(Name);
    if List = nil then
      List := FModel.Implementation_.Named(Name);
  end
  else
    List := nil;
  Found := nil;
  Required := Symbol.ParamCount > 0;
  // Types written alike first, so that overloads which differ only in the unit of a type stay apart.
  if List <> nil then
    for var Qualified in [False, True] do
      if Found = nil then
        for Candidate in List do
          if Candidate.IsRoutine and (Candidate.ImplLine = 0) and
            (((Owner <> nil) and (sfClassMember in Candidate.Flags) = (sfClassMember in Symbol.Flags)) or (Owner = nil)) then
            if SameParameters(Candidate, Symbol, Qualified) then
            begin
              Found := Candidate;
              Break;
            end;
  // An implementation may leave the parameter list out.
  if (Found = nil) and (List <> nil) and not Required then
    for Candidate in List do
      if Candidate.IsRoutine and (Candidate.ImplLine = 0) then
      begin
        Found := Candidate;
        Break;
      end;
  if Found = nil then
  begin
    // No declaration elsewhere: the implementation is the declaration.
    Found := Symbol;
    if Owner <> nil then
      Owner.AddMember(Found)
    else
      FModel.Implementation_.Add(Found);
  end;
  if Found <> Symbol then
    FModel.Discard(Symbol);
  Found.ImplLine := ANode.Line;
  Found.ImplCol := ANode.Col;
  Found.ImplFileIndex := ANode.FileIndex;
  Found.ImplEndLine := ANode.EndLine;
  Found.Body := ANode;
end;

end.
