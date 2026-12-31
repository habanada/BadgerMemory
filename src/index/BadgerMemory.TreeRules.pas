{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Errors that the syntax tree of one file shows without knowing other units: declarations against their
// implementations, names declared twice and statements that cannot stand where they are.
unit BadgerMemory.TreeRules;

interface

uses
  BadgerMemory.Ast;

type
  TTreeProblem = record
    Line, Col, Len: Integer;
    // False if the two type names can stand for the same type.
    Sure: Boolean;
    // True for a heading that differs from its declaration; writing the missing body would duplicate the method.
    Differs: Boolean;
    Rule, Message: string;
  end;

// Problems of the main file of a tree without syntax errors.
function CheckTree(ARoot: TNode): TArray<TTreeProblem>;

implementation

uses
  System.SysUtils, System.StrUtils, System.RegularExpressions, System.Generics.Collections;

type
  THeading = class
    Node: TNode;
    // Qualified name as written, and the type it belongs to, empty for a free routine.
    Name, Owner: string;
    Paired: Boolean;
    function IsClass: Boolean;
    function Kind: string;
    function Params: TArray<TNode>;
    function ResultType: string;
    function HasParams: Boolean;
  end;

function THeading.IsClass: Boolean;
begin
  Result := Node.HasDirective('class');
end;

function THeading.Kind: string;
begin
  for var I := 0 to Node.Count - 1 do
    if (Node[I].Kind = nkDirective) and MatchText(Node[I].Name,
      ['procedure', 'function', 'constructor', 'destructor', 'operator']) then
      Exit(LowerCase(Node[I].Name));
  Result := '';
end;

function THeading.Params: TArray<TNode>;
begin
  Result := nil;
  var List := Node.Find(nkParams);
  if List <> nil then
    for var I := 0 to List.Count - 1 do
      if List[I].Kind = nkParam then
        Result := Result + [List[I]];
end;

function THeading.HasParams: Boolean;
begin
  Result := Node.Find(nkParams) <> nil;
end;

function THeading.ResultType: string;
begin
  var Holder := Node.Find(nkResult);
  if (Holder = nil) or (Holder.Count = 0) then
    Exit('');
  Result := NodeText(Holder[Holder.Count - 1]);
end;

function Modifier(AParam: TNode): string;
begin
  for var I := 0 to AParam.Count - 1 do
    if (AParam[I].Kind = nkDirective) and MatchText(AParam[I].Name, ['const', 'var', 'out', 'constref']) then
      Exit(LowerCase(AParam[I].Name));
  Result := '';
end;

// The first child that is neither the modifier nor the default value.
function TypeText(AParam: TNode): string;
begin
  for var I := 0 to AParam.Count - 1 do
    if AParam[I].Kind = nkTypeAlias then
      Exit(AParam[I].Name)
    else if AParam[I].Kind <> nkDirective then
      Exit(NodeText(AParam[I]));
  Result := '';
end;

function DefaultText(AParam: TNode): string;
begin
  Result := '';
  var Typed := False;
  for var I := 0 to AParam.Count - 1 do
    if AParam[I].Kind <> nkDirective then
    begin
      if Typed then
        Exit(NodeText(AParam[I]));
      Typed := True;
    end;
end;

function IsLiteral(const AText: string): Boolean;
begin
  Result := (AText <> '') and CharInSet(AText[1], ['0'..'9', '''', '#', '$', '-']);
end;

// Names that the compiler treats as one type.
function Normalized(const AType: string): string;
const
  Aliases: array[0..8, 0..1] of string = (('longint', 'integer'), ('longword', 'cardinal'),
    ('unicodestring', 'string'), ('real', 'double'), ('widechar', 'char'), ('pwidechar', 'pchar'),
    ('dword', 'cardinal'), ('uint32', 'cardinal'), ('iinterface', 'iunknown'));
begin
  // Qualifiers go, in generic arguments as well: "TProc<Log.TToken>" is "TProc<TToken>".
  Result := TRegEx.Replace(LowerCase(AType).Replace(' ', ''), '(?:[a-z_]\w*\.)+', '');
  for var I := 0 to High(Aliases) do
    if Result = Aliases[I, 0] then
      Exit(Aliases[I, 1]);
end;

// 0 same, 1 different names that may stand for one type, 2 certainly different.
function Compare(const ALeft, ARight: string): Integer;
const
  Basic: array[0..15] of string = ('integer', 'cardinal', 'int64', 'uint64', 'byte', 'word', 'shortint', 'smallint',
    'string', 'ansistring', 'char', 'boolean', 'double', 'single', 'pointer', 'tobject');
begin
  var L := Normalized(ALeft);
  var R := Normalized(ARight);
  if L = R then
    Exit(0);
  if (MatchStr(L, Basic) and MatchStr(R, Basic)) or (L.StartsWith('arrayof') <> R.StartsWith('arrayof')) then
    Exit(2);
  Result := 1;
end;

// The differences between two headings, the first certain one in AText; AScore counts them.
function Difference(ADecl, AImpl: THeading; AAliases: TDictionary<string, string>; out ASure: Boolean;
  out AScore: Integer): string;

  // The type behind "type TName = TOther" of this file.
  function Resolved(const AType: string): string;
  begin
    Result := AType;
    var Target: string;
    for var Step := 1 to 8 do
      if AAliases.TryGetValue(LowerCase(Result), Target) then
        Result := Target
      else
        Break;
  end;

var
  Text: string;
  Sure: Boolean;
  Score: Integer;

  procedure Note(const AMessage: string; ACertain: Boolean = True);
  begin
    Inc(Score);
    if (Text = '') or ACertain and not Sure then
    begin
      Text := AMessage;
      Sure := ACertain;
    end;
  end;

begin
  Text := '';
  Sure := False;
  Score := 0;
  if ADecl.Kind <> AImpl.Kind then
    Note(Format('declared as %s, implemented as %s', [ADecl.Kind, AImpl.Kind]));
  if ADecl.IsClass <> AImpl.IsClass then
    Note(IfThen(ADecl.IsClass, '"class" is missing in the implementation',
      '"class" is not part of the declaration'));
  // The implementation may leave out the whole parameter list together with the result type.
  if AImpl.HasParams or (AImpl.ResultType <> '') then
  begin
    var Left := ADecl.Params;
    var Right := AImpl.Params;
    if Length(Left) <> Length(Right) then
      Note(Format('%d parameters declared, %d implemented', [Length(Left), Length(Right)]))
    else
      for var I := 0 to High(Left) do
      begin
        if not SameText(Left[I].Name, Right[I].Name) then
          Note(Format('parameter %d is "%s" in the declaration and "%s" here', [I + 1, Left[I].Name, Right[I].Name]));
        if Modifier(Left[I]) <> Modifier(Right[I]) then
          Note(Format('parameter "%s" is "%s" in the declaration and "%s" here', [Left[I].Name,
            Trim(Modifier(Left[I]) + ' ' + Left[I].Name), Trim(Modifier(Right[I]) + ' ' + Right[I].Name)]));
        var Found := Compare(Resolved(TypeText(Left[I])), Resolved(TypeText(Right[I])));
        if Found > 0 then
          Note(Format('parameter "%s" is %s in the declaration and %s here', [Left[I].Name, TypeText(Left[I]),
            TypeText(Right[I])]), Found = 2);
        if (DefaultText(Right[I]) <> '') and not SameText(DefaultText(Left[I]), DefaultText(Right[I])) then
          // A named constant may hold the same value as a literal.
          Note(Format('the default of "%s" differs from the declaration', [Left[I].Name]),
            IsLiteral(DefaultText(Left[I])) and IsLiteral(DefaultText(Right[I])));
      end;
    var Found := Compare(Resolved(ADecl.ResultType), Resolved(AImpl.ResultType));
    if (Found > 0) and (ADecl.Kind = AImpl.Kind) then
      Note(Format('the result is %s in the declaration and %s here', [ADecl.ResultType, AImpl.ResultType]),
        (Found = 2) or (AImpl.ResultType = ''));
  end;
  ASure := Sure;
  AScore := Score;
  Result := Text;
end;

function Heading(ANode: TNode; const AName, AOwner: string): THeading;
begin
  Result := THeading.Create;
  Result.Node := ANode;
  Result.Name := AName.Replace('&', '');
  Result.Owner := AOwner.Replace('&', '');
end;

// Classes of the file that name an ancestor, whose members are unknown here.
procedure CollectDerived(ANode: TNode; const APrefix: string; ADerived: TDictionary<string, Boolean>);
begin
  if ANode.Kind = nkTypeDecl then
  begin
    for var I := 0 to ANode.Count - 1 do
    begin
      if ANode[I].Has(nkAncestors) then
        ADerived.AddOrSetValue(LowerCase(APrefix + ANode.Name), True);
      CollectDerived(ANode[I], APrefix + ANode.Name + '.', ADerived);
    end;
    Exit;
  end;
  for var I := 0 to ANode.Count - 1 do
    CollectDerived(ANode[I], APrefix, ADerived);
end;

procedure CollectAliases(ANode: TNode; AAliases: TDictionary<string, string>);
begin
  if (ANode.Kind = nkTypeDecl) and (ANode.Count = 1) and (ANode[0].Kind = nkTypeName) and (ANode[0].Count = 0) then
    AAliases.AddOrSetValue(LowerCase(ANode.Name), ANode[0].Name);
  for var I := 0 to ANode.Count - 1 do
    CollectAliases(ANode[I], AAliases);
end;

// Methods of the classes and records declared below ANode.
procedure CollectTypes(ANode: TNode; const APrefix: string; ADeclared: TObjectList<THeading>;
  ATypes: TDictionary<string, Boolean>);

  procedure Members(AType: TNode; const AOwner: string);
  begin
    for var I := 0 to AType.Count - 1 do
      if AType[I].Kind = nkRoutine then
      begin
        var Item := AType[I];
        if not Item.HasDirective('abstract') and not Item.HasDirective('external') then
          ADeclared.Add(Heading(Item, AOwner + '.' + Item.Name, AOwner));
      end
      else
        CollectTypes(AType[I], AOwner + '.', ADeclared, ATypes);
  end;

begin
  if (ANode.Kind = nkTypeDecl) and (ANode.Count > 0) then
  begin
    for var I := 0 to ANode.Count - 1 do
      if ANode[I].Kind in [nkClassType, nkRecordType, nkObjectType, nkHelperType] then
      begin
        // False marks "TName" beside "TName<T>": a heading does not tell which of the two it belongs to.
        var Key := LowerCase(APrefix + ANode.Name);
        var Methods := ANode[I].Has(nkRoutine);
        for var J := 0 to ANode[I].Count - 1 do
          Methods := Methods or (ANode[I][J].Kind = nkVisibility);
        ATypes.AddOrSetValue(Key, not (Methods and ATypes.ContainsKey(Key)));
        Members(ANode[I], APrefix + ANode.Name);
      end;
    Exit;
  end;
  // Types that are local to a routine have no methods.
  if ANode.Kind = nkRoutine then
    Exit;
  for var I := 0 to ANode.Count - 1 do
    CollectTypes(ANode[I], APrefix, ADeclared, ATypes);
end;

function CheckTree(ARoot: TNode): TArray<TTreeProblem>;
var
  Declared, Implemented: TObjectList<THeading>;
  Types, Derived: TDictionary<string, Boolean>;
  Aliases: TDictionary<string, string>;
  Problems: TList<TTreeProblem>;

  procedure Add(ANode: TNode; ASure, ADiffers: Boolean; const ARule, AMessage: string);
  var
    Problem: TTreeProblem;
  begin
    if ANode.FileIndex <> 0 then
      Exit;
    Problem.Line := ANode.Line;
    Problem.Col := ANode.Col;
    Problem.Len := Length(ANode.Name) - (LastDelimiter('.', ANode.Name));
    Problem.Sure := ASure;
    Problem.Differs := ADiffers;
    Problem.Rule := ARule;
    Problem.Message := AMessage;
    Problems.Add(Problem);
  end;

  procedure CollectSection(ASection: TNode; AInterface: Boolean);
  begin
    for var I := 0 to ASection.Count - 1 do
    begin
      var Item := ASection[I];
      if Item.Kind <> nkRoutine then
        Continue;
      var Dot := LastDelimiter('.', Item.Name);
      if AInterface then
      begin
        if not Item.HasDirective('external') then
          Declared.Add(Heading(Item, Item.Name, ''));
      end
      else if Item.HasDirective('forward') then
        Declared.Add(Heading(Item, Item.Name, ''))
      else
        Implemented.Add(Heading(Item, Item.Name, Copy(Item.Name, 1, Dot - 1)));
    end;
  end;

  // Pairs headings of one name that agree; AShort pairs headings without a parameter list.
  procedure Pair(AShort: Boolean);
  var
    Sure: Boolean;
    Score: Integer;
  begin
    for var Impl in Implemented do
    begin
      if Impl.Paired or AShort and (Impl.HasParams or (Impl.ResultType <> '')) then
        Continue;
      var Match: THeading := nil;
      var Count := 0;
      for var Decl in Declared do
        // A heading without a parameter list says nothing about declared parameters.
        if not Decl.Paired and SameText(Decl.Name, Impl.Name) and (Decl.IsClass = Impl.IsClass) and
          (Decl.Kind = Impl.Kind) and (AShort or Impl.HasParams or (Decl.Params = nil)) and (AShort or (Difference(Decl, Impl, Aliases, Sure, Score) = '')) then
        begin
          Match := Decl;
          Inc(Count);
          if not AShort then
            Break;
        end;
      // Overloads cannot be told apart without the parameters.
      if AShort then
      begin
        Count := 0;
        for var Decl in Declared do
          if SameText(Decl.Name, Impl.Name) and (Decl.IsClass = Impl.IsClass) then
            Inc(Count);
      end;
      if (Match <> nil) and (not AShort or (Count = 1)) then
      begin
        Match.Paired := True;
        Impl.Paired := True;
      end;
    end;
  end;

  // Methods of one name need "overload"; two alike cannot be told apart at all.
  procedure CheckOverloads;
  begin
    for var I := 1 to Declared.Count - 1 do
      for var J := 0 to I - 1 do
      begin
        var A := Declared[J];
        var B := Declared[I];
        // Operators and class constructors stand beside methods of the same name.
        if not SameText(A.Name, B.Name) or (A.IsClass <> B.IsClass) or (A.Kind = 'operator') or (B.Kind = 'operator') or
          A.IsClass and ((A.Kind = 'constructor') <> (B.Kind = 'constructor')) then
          Continue;
        var Sure: Boolean;
        var Score: Integer;
        if (B.HasParams = A.HasParams) and (Difference(A, B, Aliases, Sure, Score) = '') then
        begin
          Add(B.Node, True, True, 'declared-twice',
            Format('%s is declared a second time, see line %d', [B.Name, A.Node.Line]));
          // One body serves both; the second one does not lack its own.
          B.Paired := True;
        end
        // An overriding method inherits "overload" from the method it overrides.
        else if not (A.Node.HasDirective('overload') or A.Node.HasDirective('override')) or
          not (B.Node.HasDirective('overload') or B.Node.HasDirective('override')) then
          Add(B.Node, True, True, 'overload-missing',
            Format('%s is declared more than once, every declaration needs "overload"', [B.Name]))
        else
          Continue;
        Break;
      end;
  end;

  // A name that two declarations of one list share. AKey keeps generic types of different arity apart.
  procedure Once(ASeen: TDictionary<string, Integer>; ANode: TNode; const AKey: string);
  var
    Line: Integer;
  begin
    if ASeen.TryGetValue(LowerCase(AKey), Line) then
      Add(ANode, True, False, 'declared-twice', Format('"%s" is declared a second time, see line %d',
        [ANode.Name, Line]))
    else
      ASeen.Add(LowerCase(AKey), ANode.Line);
  end;

  // Variables, constants and types directly in ANode.
  procedure Names(ANode: TNode; ASeen: TDictionary<string, Integer>);
  begin
    for var I := 0 to ANode.Count - 1 do
    begin
      var Section := ANode[I];
      if not (Section.Kind in [nkVarSection, nkThreadVarSection, nkConstSection, nkResourceStrings, nkTypeSection]) then
        Continue;
      for var J := 0 to Section.Count - 1 do
      begin
        var Item := Section[J];
        if Item.Kind in [nkVarDecl, nkConstDecl] then
          Once(ASeen, Item, Item.Name)
        else if Item.Kind = nkTypeDecl then
        begin
          // "TName = class;" announces a type that follows.
          var Forward_ := False;
          var Arity := 0;
          for var K := 0 to Item.Count - 1 do
            if Item[K].Kind = nkGenericParams then
              Arity := Item[K].Count
            else if (Item[K].Kind in [nkClassType, nkInterfaceType, nkDispinterfaceType]) and (Item[K].Count = 0) and
              (Item[K].EndLine = Item[K].StartLine) then
              Forward_ := True;
          if not Forward_ then
            Once(ASeen, Item, Item.Name + '`' + Arity.ToString);
        end;
      end;
    end;
  end;

  procedure CheckUses;
  var
    Seen: TDictionary<string, Integer>;
  begin
    Seen := TDictionary<string, Integer>.Create;
    try
      for var I := 0 to ARoot.Count - 1 do
      begin
        var List := ARoot[I].Find(nkUses);
        if List = nil then
          Continue;
        for var J := 0 to List.Count - 1 do
          if SameText(List[J].Name, ARoot.Name) and (ARoot.Kind = nkUnit) then
            Add(List[J], True, False, 'unit-uses-itself', 'The unit uses itself')
          else
            Once(Seen, List[J], List[J].Name);
      end;
    finally
      Seen.Free;
    end;
  end;

  procedure CheckNames;
  var
    Seen: TDictionary<string, Integer>;

    procedure Locals(ANode: TNode);
    begin
      if ANode.Kind in [nkRoutine, nkAnonymousMethod] then
      begin
        var Own := TDictionary<string, Integer>.Create;
        try
          var List := ANode.Find(nkParams);
          if (List <> nil) and ANode.Has(nkBlock) then
            for var I := 0 to List.Count - 1 do
              if List[I].Kind = nkParam then
                Once(Own, List[I], List[I].Name);
          Names(ANode, Own);
        finally
          Own.Free;
        end;
      end;
      for var I := 0 to ANode.Count - 1 do
        Locals(ANode[I]);
    end;

  begin
    Seen := TDictionary<string, Integer>.Create;
    try
      if ARoot.Kind = nkUnit then
      begin
        for var I := 0 to ARoot.Count - 1 do
          Names(ARoot[I], Seen);
      end
      else
        Names(ARoot, Seen);
    finally
      Seen.Free;
    end;
    Locals(ARoot);
  end;

type
  // What surrounds a statement.
  TScope = record
    Routine: TNode;
    InLoop, InWith, HasResult, Inherits: Boolean;
    // Loop variables and untyped constants, both closed by ";".
    Counters, Constants: string;
  end;

  procedure Statements(ANode: TNode; AScope: TScope);
  begin
    case ANode.Kind of
      nkRoutine, nkAnonymousMethod:
        begin
          var Outer := AScope;
          AScope := Default(TScope);
          AScope.Routine := ANode;
          AScope.HasResult := ANode.Has(nkResult) or SameText(ANode.Name, 'function') or
            ANode.HasDirective('function') or ANode.HasDirective('operator');
          // A method may inherit a "Break" or "Continue" of its own from an ancestor.
          var Owner := LowerCase(Copy(ANode.Name, 1, LastDelimiter('.', ANode.Name) - 1));
          AScope.Inherits := Outer.Inherits or (ANode.Kind = nkRoutine) and (Owner <> '') and
            (Derived.ContainsKey(Owner) or not Types.ContainsKey(Owner));
          AScope.Constants := ';';
          AScope.Counters := ';';
          for var I := 0 to ANode.Count - 1 do
            if ANode[I].Kind = nkConstSection then
              for var J := 0 to ANode[I].Count - 1 do
                if (ANode[I][J].Kind = nkConstDecl) and (ANode[I][J].Count = 1) then
                  AScope.Constants := AScope.Constants + LowerCase(ANode[I][J].Name) + ';';
        end;
      nkWhile, nkRepeat:
        AScope.InLoop := True;
      nkFor, nkForIn:
        if ANode.Count > 0 then
        begin
          AScope.InLoop := True;
          var Variable := ANode[0];
          if (Variable.Kind = nkInlineVar) and (Variable.Count > 0) then
            Variable := Variable[0];
          AScope.Counters := AScope.Counters + LowerCase(Variable.Name) + ';';
        end;
      nkWith:
        AScope.InWith := True;
      nkExpressionStatement:
        if (ANode.Count > 0) and (AScope.Routine <> nil) then
        begin
          var Value := ANode[0];
          if (Value.Kind = nkIdentifier) and MatchText(Value.Name, ['break', 'continue']) and not AScope.InLoop and
            not AScope.InWith and not AScope.Inherits then
            Add(Value, True, False, 'outside-loop', Format('"%s" stands outside of a loop', [Value.Name]));
          if (Value.Kind = nkCall) and (Value.Count > 1) and (Value[0].Kind = nkIdentifier) and
            SameText(Value[0].Name, 'exit') and not AScope.HasResult then
            Add(Value[0], True, False, 'exit-value', 'Exit cannot return a value from a routine without a result');
        end;
      nkAssign:
        if (ANode.Count = 2) and (ANode[0].Kind = nkIdentifier) and not AScope.InWith then
        begin
          var Key := ';' + LowerCase(ANode[0].Name) + ';';
          if ContainsStr(AScope.Counters, Key) then
            Add(ANode[0], True, False, 'loop-variable-assigned',
              Format('The loop variable "%s" cannot be assigned', [ANode[0].Name]))
          else if ContainsStr(AScope.Constants, Key) then
            Add(ANode[0], True, False, 'constant-assigned',
              Format('"%s" is a constant and cannot be assigned', [ANode[0].Name]));
        end;
      nkCase:
        begin
          var Labels := TDictionary<string, Boolean>.Create;
          try
            for var I := 1 to ANode.Count - 1 do
              if ANode[I].Kind = nkCaseBranch then
                for var J := 0 to ANode[I].Count - 1 do
                begin
                  var Item := ANode[I][J];
                  if not (Item.Kind in [nkIdentifier, nkNumber, nkString, nkMember]) then
                    Continue;
                  var Key := NodeText(Item);
                  if Item.Kind <> nkString then
                    Key := LowerCase(Key);
                  if Labels.ContainsKey(Key) then
                    Add(Item, True, False, 'duplicate-case-label', Format('The case label %s stands twice', [Key]))
                  else
                    Labels.Add(Key, True);
                end;
          finally
            Labels.Free;
          end;
        end;
    end;
    for var I := 0 to ANode.Count - 1 do
      Statements(ANode[I], AScope);
  end;

begin
  Result := nil;
  if not (ARoot.Kind in [nkUnit, nkProgram, nkLibrary]) then
    Exit;
  Declared := TObjectList<THeading>.Create;
  Implemented := TObjectList<THeading>.Create;
  Types := TDictionary<string, Boolean>.Create;
  Aliases := TDictionary<string, string>.Create;
  Derived := TDictionary<string, Boolean>.Create;
  Problems := TList<TTreeProblem>.Create;
  try
    CollectAliases(ARoot, Aliases);
    CollectDerived(ARoot, '', Derived);
    CollectTypes(ARoot, '', Declared, Types);
    if ARoot.Kind = nkUnit then
      for var I := 0 to ARoot.Count - 1 do
      begin
        if ARoot[I].Kind = nkInterfaceSection then
          CollectSection(ARoot[I], True)
        else if ARoot[I].Kind = nkImplementationSection then
          CollectSection(ARoot[I], False);
      end
    else
      CollectSection(ARoot, False);
    var Single: Boolean;
    for var I := Declared.Count - 1 downto 0 do
      if Types.TryGetValue(LowerCase(Declared[I].Owner), Single) and not Single then
        Declared.Delete(I);
    for var I := Implemented.Count - 1 downto 0 do
      if Types.TryGetValue(LowerCase(Implemented[I].Owner), Single) and not Single then
        Implemented.Delete(I);
    Pair(False);
    Pair(True);
    CheckOverloads;
    for var Impl in Implemented do
    begin
      if Impl.Paired then
        Continue;
      var Best: THeading := nil;
      var BestText := '';
      var BestSure := False;
      var BestScore := MaxInt;
      var Twice := False;
      for var Decl in Declared do
        if SameText(Decl.Name, Impl.Name) then
        begin
          var Sure: Boolean;
          var Score: Integer;
          var Text := Difference(Decl, Impl, Aliases, Sure, Score);
          if Decl.Paired then
            Twice := Twice or (Text = '')
          else if Score < BestScore then
          begin
            Best := Decl;
            BestText := Text;
            BestSure := Sure;
            BestScore := Score;
          end;
        end;
      if Best <> nil then
      begin
        Best.Paired := True;
        // Without a difference, only the overloads kept a short heading from being paired.
        if BestText = '' then
          Add(Impl.Node, True, True, 'declaration-mismatch',
            Format('%s is overloaded, the implementation has to repeat the parameters', [Impl.Name]))
        else
          Add(Impl.Node, BestSure, True, 'declaration-mismatch',
            Format('%s differs from the declaration in line %d: %s', [Impl.Name, Best.Node.Line, BestText]));
      end
      else if Twice then
        Add(Impl.Node, True, False, 'implemented-twice', Impl.Name + ' is implemented a second time')
      else if (Impl.Owner <> '') and Types.ContainsKey(LowerCase(Impl.Owner)) then
        Add(Impl.Node, True, False, 'undeclared-method', Format('%s is not declared in %s', [Impl.Name, Impl.Owner]));
    end;
    for var Decl in Declared do
      if not Decl.Paired then
        Add(Decl.Node, True, False, 'missing-implementation', Decl.Name + ' has no implementation');
    CheckUses;
    CheckNames;
    Statements(ARoot, Default(TScope));
    Result := Problems.ToArray;
  finally
    Derived.Free;
    Aliases.Free;
    Problems.Free;
    Types.Free;
    Implemented.Free;
    Declared.Free;
  end;
end;

end.
