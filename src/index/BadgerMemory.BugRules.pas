{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Rules for code that compiles and does something else than it says: exceptions that are never raised, format
// strings that do not match their arguments, accessors that call themselves and similar.
unit BadgerMemory.BugRules;

interface

uses
  System.SysUtils, BadgerMemory.Ast, BadgerMemory.Model, BadgerMemory.Resolver;

type
  TSymbolLookup = reference to function(ANode: TNode): TSymbol;
  TBugReport = reference to procedure(ANode: TNode; const ARule, AMessage: string);

// Findings of the main file of a tree. The lookup gives the declaration a name stands for, nil if unknown.
procedure CheckBugs(ARoot: TNode; AResolver: TResolver; const ALookup: TSymbolLookup; const AReport: TBugReport);

implementation

uses
  System.StrUtils, System.Generics.Collections, System.RegularExpressions;

type
  TAccessor = record
    PropertyName: string;
    Writer: Boolean;
  end;

  TBugRules = class
  private
    FResolver: TResolver;
    FLookup: TSymbolLookup;
    FReport: TBugReport;
    // "class.method" in lower case of the accessors of the properties without an index.
    FAccessors: TDictionary<string, TAccessor>;
    FWithDepth: Integer;
    // The current routine allocates with NewInstance and then runs the constructor on the variable.
    FRawInstance: Boolean;
    procedure CollectAccessors(ANode: TNode);
    procedure Visit(ANode: TNode);
    procedure CheckDiscarded(ANode: TNode);
    procedure CheckConstructorCall(ANode: TNode);
    procedure CheckSelfAssignment(ANode: TNode);
    procedure CheckCall(ANode: TNode);
    procedure CheckFormat(ANode: TNode; const AName: string);
    procedure CheckIfThen(ANode: TNode);
    procedure CheckSizeOf(ANode: TNode);
    procedure CheckPos(ANode: TNode);
    procedure CheckHandlers(ANode: TNode);
    procedure CheckRaiseInFinally(ANode: TNode);
    procedure CheckAccessor(ANode: TNode);
    procedure CheckAccessorBody(ANode: TNode; const AAccessor: TAccessor);
    function IsValue(ASymbol: TSymbol): Boolean;
  end;

// A chain of names such as "A.B.C"; empty for anything else.
function Dotted(ANode: TNode): string;
begin
  Result := '';
  if ANode.Kind = nkIdentifier then
    Result := ANode.Name
  else if (ANode.Kind = nkMember) and (ANode.Count > 0) then
  begin
    Result := Dotted(ANode[0]);
    if Result <> '' then
      Result := Result + '.' + ANode.Name;
  end;
end;

function LastPart(const AName: string): string;
begin
  Result := Copy(AName, AName.LastIndexOf('.') + 2, MaxInt);
end;

// The name of the called routine without its qualifier, empty if the call is not made by name.
function CalledName(ACall: TNode): string;
begin
  Result := '';
  if (ACall.Kind = nkCall) and (ACall.Count > 0) and (ACall[0].Kind in [nkIdentifier, nkMember]) then
    Result := ACall[0].Name;
end;

// Whether the expression reads through the named value; with AItems only an access to one of its items counts.
function Reads(ANode: TNode; const AText: string; AItems: Boolean): Boolean;
var
  I: Integer;
begin
  if (ANode.Count > 0) and SameText(NodeText(ANode[0]), AText) then
    if AItems then
    begin
      if (ANode.Kind = nkIndex) or (ANode.Kind = nkMember) and MatchText(ANode.Name, ['Items', 'First', 'Last']) then
        Exit(True);
    end
    else if ANode.Kind in [nkMember, nkIndex, nkDeref] then
      Exit(True);
  for I := 0 to ANode.Count - 1 do
    if Reads(ANode[I], AText, AItems) then
      Exit(True);
  Result := False;
end;

function Mentions(ANode: TNode; const AName: string): Boolean;
var
  I: Integer;
begin
  if (ANode.Kind in [nkIdentifier, nkMember]) and SameText(ANode.Name, AName) then
    Exit(True);
  for I := 0 to ANode.Count - 1 do
    if Mentions(ANode[I], AName) then
      Exit(True);
  Result := False;
end;

// The text of a literal or of literals joined by "+", without the quotes; False for anything else.
function LiteralText(ANode: TNode; var AText: string): Boolean;
begin
  if (ANode.Kind = nkBinary) and (ANode.Name = '+') then
    Exit(LiteralText(ANode[0], AText) and LiteralText(ANode[1], AText));
  // Character codes could spell a "%".
  Result := (ANode.Kind = nkString) and (Length(ANode.Name) >= 2) and ANode.Name.StartsWith('''') and
    ANode.Name.EndsWith('''') and not ANode.Name.StartsWith('''''''') and not ANode.Name.Contains('''#');
  if Result then
    AText := AText + Copy(ANode.Name, 2, Length(ANode.Name) - 2);
end;

// The number of arguments a format string reads.
function FormatArguments(const AText: string): Integer;
var
  Match: TMatch;
  Next: Integer;
begin
  Result := 0;
  Next := 0;
  for Match in TRegEx.Matches(AText, '%(%|(?:(\*|\d+):)?-?(\*|\d+)?(?:\.(\*|\d+))?[dDuUeEfFgGnNmMpPsSxX])') do
  begin
    if Match.Value = '%%' then
      Continue;
    // "%1:s" continues from the given index; a "*" takes an argument of its own.
    if (Match.Groups.Count > 2) and (Match.Groups[2].Value <> '') and (Match.Groups[2].Value <> '*') then
      Next := StrToIntDef(Match.Groups[2].Value, Next);
    Inc(Next, Match.Value.CountChar('*'));
    Inc(Next);
    if Next > Result then
      Result := Next;
  end;
end;

function TBugRules.IsValue(ASymbol: TSymbol): Boolean;
begin
  Result := (ASymbol <> nil) and (ASymbol.Kind in [skVar, skLocal, skParam, skField]);
end;

procedure TBugRules.CollectAccessors(ANode: TNode);
var
  I, J, K: Integer;
  Member, Specifier: TNode;
  Accessor: TAccessor;
begin
  if (ANode.Kind = nkTypeDecl) then
    for I := 0 to ANode.Count - 1 do
      if ANode[I].Kind in [nkClassType, nkRecordType] then
        for J := 0 to ANode[I].Count - 1 do
        begin
          Member := ANode[I][J];
          if (Member.Kind <> nkProperty) or Member.Has(nkParams) then
            Continue;
          for K := 0 to Member.Count - 1 do
          begin
            Specifier := Member[K];
            if (Specifier.Kind = nkSpecifier) and ((Specifier.Name = 'read') or (Specifier.Name = 'write')) and
              (Specifier.Count = 1) and (Specifier[0].Kind = nkIdentifier) then
            begin
              Accessor.PropertyName := Member.Name;
              Accessor.Writer := Specifier.Name = 'write';
              FAccessors.AddOrSetValue(LowerCase(ANode.Name + '.' + Specifier[0].Name), Accessor);
            end;
          end;
        end;
  for I := 0 to ANode.Count - 1 do
    CollectAccessors(ANode[I]);
end;

// "EError.Create(...)" as a statement of its own.
procedure TBugRules.CheckDiscarded(ANode: TNode);
var
  Value: TNode;
  Name: string;
  Symbol: TSymbol;
begin
  if ANode.Count <> 1 then
    Exit;
  Value := ANode[0];
  if Value.Kind = nkCall then
    Value := Value[0];
  if (Value.Kind <> nkMember) or not StartsText('Create', Value.Name) then
    Exit;
  Name := LastPart(Dotted(Value[0]));
  if (Name <> 'Exception') and not ((Length(Name) > 2) and (Name[1] = 'E') and CharInSet(Name[2], ['A'..'Z']) and
    CharInSet(Name[3], ['a'..'z'])) then
    Exit;
  Symbol := FLookup(Value[0]);
  if (Symbol = nil) or (Symbol.Kind = skClass) then
    FReport(Value, 'exception-not-raised', Format('"%s" is created but not raised', [Name]));
end;

// "List.Create" on a variable runs the constructor again on the existing object.
procedure TBugRules.CheckConstructorCall(ANode: TNode);
var
  Value: TNode;
  Symbol, Base: TSymbol;
  BaseType: TVal;
begin
  if FRawInstance then
    Exit;
  Value := ANode;
  if Value.Kind = nkCall then
    Value := Value[0];
  if (Value.Kind <> nkMember) or not (Value[0].Kind in [nkIdentifier, nkMember]) or
    SameText(Value[0].Name, 'Self') then
    Exit;
  Symbol := FLookup(Value);
  Base := FLookup(Value[0]);
  if (Symbol = nil) or (Symbol.Kind <> skConstructor) or not IsValue(Base) then
    Exit;
  BaseType := FResolver.TypeOfSymbol(Base, nil);
  if (BaseType <> nil) and (BaseType.Kind = vtInstance) and (BaseType.Symbol <> nil) and
    (BaseType.Symbol.Kind = skClass) then
    FReport(Value, 'constructor-on-instance',
      Format('"%s" is a variable; calling its constructor creates no object', [Value[0].Name]));
end;

// Only variables and fields: assigning a property to itself calls its setter and can be intended.
procedure TBugRules.CheckSelfAssignment(ANode: TNode);
var
  Target, Root: TNode;
begin
  if (FWithDepth > 0) or (ANode.Count <> 2) or not SameText(NodeText(ANode[0]), NodeText(ANode[1])) then
    Exit;
  Target := ANode[0];
  Root := Target;
  while (Root.Kind in [nkIndex, nkDeref]) and (Root.Count > 0) do
    Root := Root[0];
  if (Root.Kind in [nkIdentifier, nkMember]) and IsValue(FLookup(Root)) then
    FReport(Root, 'self-assignment', Format('"%s" is assigned to itself', [NodeText(Target)]));
end;

procedure TBugRules.CheckFormat(ANode: TNode; const AName: string);
var
  Symbol: TSymbol;
  Text: string;
  Needed, Given: Integer;
begin
  if (ANode.Count < 3) or (ANode[2].Kind <> nkSet) then
    Exit;
  // A routine of the project with the same name has rules of its own.
  Symbol := FLookup(ANode[0]);
  if SameText(AName, 'Format') and (Symbol <> nil) and (Symbol.Owner <> nil) and
    not SameText(Symbol.Owner.Name, 'System.SysUtils') then
    Exit;
  for var I := 0 to ANode[2].Count - 1 do
    if ANode[2][I].Kind = nkRange then
      Exit;
  Text := '';
  if not LiteralText(ANode[1], Text) then
    Exit;
  Needed := FormatArguments(Text);
  Given := ANode[2].Count;
  if Needed <> Given then
    FReport(ANode[0], 'format-args',
      Format('The format string reads %d argument(s), %d are passed', [Needed, Given]));
end;

// Both branches are evaluated before IfThen runs, so a guard in the condition protects neither.
procedure TBugRules.CheckIfThen(ANode: TNode);
var
  Guarded: string;
  Condition: TNode;
  Items: Boolean;
begin
  if ANode.Count < 3 then
    Exit;
  Condition := ANode[1];
  Guarded := '';
  // A condition on the number of items protects the items only, not the list.
  Items := False;
  if (Condition.Kind = nkCall) and SameText(CalledName(Condition), 'Assigned') and (Condition.Count = 2) then
    Guarded := NodeText(Condition[1])
  else if (Condition.Kind = nkBinary) and (Condition.Count = 2) then
    if Condition[1].Kind = nkNil then
      Guarded := NodeText(Condition[0])
    else if (Condition[0].Kind = nkMember) and SameText(Condition[0].Name, 'Count') then
    begin
      Guarded := NodeText(Condition[0][0]);
      Items := True;
    end
    else if (Condition[0].Kind = nkCall) and SameText(CalledName(Condition[0]), 'Length') and
      (Condition[0].Count = 2) then
    begin
      Guarded := NodeText(Condition[0][1]);
      Items := True;
    end;
  if Guarded = '' then
    Exit;
  for var I := 2 to ANode.Count - 1 do
    if Reads(ANode[I], Guarded, Items) then
    begin
      FReport(ANode[0], 'ifthen-side-effect',
        Format('IfThen evaluates both branches; "%s" is used even if the condition excludes it', [Guarded]));
      Exit;
    end;
end;

// "FillChar(P^, SizeOf(P), 0)" takes the size of the pointer.
procedure TBugRules.CheckSizeOf(ANode: TNode);
var
  I, J: Integer;
  Name: string;
begin
  for I := 1 to ANode.Count - 1 do
    if (ANode[I].Kind = nkCall) and SameText(CalledName(ANode[I]), 'SizeOf') and (ANode[I].Count = 2) then
    begin
      Name := NodeText(ANode[I][1]);
      for J := 1 to ANode.Count - 1 do
        if (ANode[J].Kind = nkDeref) and SameText(NodeText(ANode[J][0]), Name) then
        begin
          FReport(ANode[I][0], 'sizeof-pointer',
            Format('SizeOf(%s) is the size of the pointer, not of %s^', [Name, Name]));
          Exit;
        end;
    end;
end;

// "Pos(Line, ',')" searches the whole line inside one character.
procedure TBugRules.CheckPos(ANode: TNode);
var
  Text: string;
  Symbol: TSymbol;
  Value: TVal;
begin
  if (ANode.Count < 3) or (ANode[1].Kind = nkString) then
    Exit;
  Text := '';
  if not LiteralText(ANode[2], Text) or not ((Length(Text) = 1) or (Text = '''''')) then
    Exit;
  Symbol := FLookup(ANode[1]);
  if Symbol <> nil then
  begin
    Value := FResolver.TypeOfSymbol(Symbol, nil);
    if (Value <> nil) and (Value.Kind = vtBuiltin) and MatchText(Value.Name, ['Char', 'AnsiChar', 'WideChar']) then
      Exit;
  end;
  FReport(ANode[0], 'pos-arguments-swapped', 'Pos takes the searched text first; the arguments look swapped');
end;

procedure TBugRules.CheckCall(ANode: TNode);
var
  Name: string;
begin
  Name := CalledName(ANode);
  if MatchText(Name, ['Format', 'CreateFmt']) then
    CheckFormat(ANode, Name)
  else if SameText(Name, 'IfThen') then
    CheckIfThen(ANode)
  else if MatchText(Name, ['FillChar', 'Move', 'ZeroMemory', 'FillMemory', 'CopyMemory', 'MoveMemory']) then
    CheckSizeOf(ANode)
  else if SameText(Name, 'Pos') and (ANode[0].Kind = nkIdentifier) then
    CheckPos(ANode);
end;

// A handler for a base class takes every exception of the handlers that follow it.
procedure TBugRules.CheckHandlers(ANode: TNode);
var
  I, J: Integer;
  Earlier, Later: TSymbol;
  Covered: Boolean;
begin
  for I := 1 to ANode.Count - 1 do
  begin
    if (ANode[I].Kind <> nkHandler) or (ANode[I].Count = 0) then
      Continue;
    Later := FLookup(ANode[I][0]);
    for J := 0 to I - 1 do
    begin
      if (ANode[J].Kind <> nkHandler) or (ANode[J].Count = 0) then
        Continue;
      Covered := SameText(LastPart(ANode[J][0].Name), 'Exception') or SameText(ANode[J][0].Name, ANode[I][0].Name);
      if not Covered and (Later <> nil) then
      begin
        Earlier := FLookup(ANode[J][0]);
        if Earlier <> nil then
          for var Base in FResolver.Ancestors(Later) do
            if Base = Earlier then
              Covered := True;
      end;
      if Covered then
      begin
        FReport(ANode[I][0], 'except-handler-order', Format('"%s" is never reached: "%s" handles it before',
          [ANode[I][0].Name, ANode[J][0].Name]));
        Break;
      end;
    end;
  end;
end;

// Raising while the finally block runs for another exception replaces that exception.
procedure TBugRules.CheckRaiseInFinally(ANode: TNode);
var
  I: Integer;
begin
  if ANode.Kind = nkRaise then
    FReport(ANode, 'raise-in-finally', 'A raise in a finally block replaces the exception that is on its way');
  // A nested try handles its own exceptions, an anonymous method runs elsewhere.
  if ANode.Kind in [nkTry, nkAnonymousMethod] then
    Exit;
  for I := 0 to ANode.Count - 1 do
    CheckRaiseInFinally(ANode[I]);
end;

procedure TBugRules.CheckAccessorBody(ANode: TNode; const AAccessor: TAccessor);
var
  I: Integer;
  Target: TNode;
  Symbol: TSymbol;

  function IsOwnProperty(AName: TNode): Boolean;
  begin
    Result := SameText(AName.Name, AAccessor.PropertyName) and ((AName.Kind = nkIdentifier) or
      (AName.Kind = nkMember) and SameText(AName[0].Name, 'Self'));
    if Result then
    begin
      Symbol := FLookup(AName);
      Result := (Symbol <> nil) and (Symbol.Kind = skProperty);
    end;
  end;

begin
  // The names of a "with" can belong to another object, "inherited X" is the property of the ancestor.
  if ANode.Kind in [nkWith, nkInherited] then
    Exit;
  if AAccessor.Writer then
  begin
    if (ANode.Kind = nkAssign) and (ANode.Count = 2) then
    begin
      Target := ANode[0];
      // Assigning another value, as in "Active := False", ends with the next call; passing the parameter on does not.
      Symbol := FLookup(ANode[1]);
      if (Symbol <> nil) and (Symbol.Kind = skParam) and IsOwnProperty(Target) then
        FReport(Target, 'setter-recursion', Format('The setter of "%s" assigns the property and calls itself',
          [AAccessor.PropertyName]));
    end;
  end
  else if (ANode.Kind = nkAssign) and (ANode.Count = 2) then
  begin
    // The target of an assignment in a getter is no read.
    CheckAccessorBody(ANode[1], AAccessor);
    Exit;
  end
  else if IsOwnProperty(ANode) then
  begin
    FReport(ANode, 'setter-recursion', Format('The getter of "%s" reads the property and calls itself',
      [AAccessor.PropertyName]));
    Exit;
  end;
  for I := 0 to ANode.Count - 1 do
    CheckAccessorBody(ANode[I], AAccessor);
end;

procedure TBugRules.CheckAccessor(ANode: TNode);
var
  Accessor: TAccessor;
  Body: TNode;
begin
  Body := ANode.Find(nkBlock);
  if (Body <> nil) and FAccessors.TryGetValue(LowerCase(ANode.Name), Accessor) then
    CheckAccessorBody(Body, Accessor);
end;

procedure TBugRules.Visit(ANode: TNode);
var
  I: Integer;
  Raw: Boolean;
begin
  Raw := FRawInstance;
  case ANode.Kind of
    nkExpressionStatement:
      begin
        CheckDiscarded(ANode);
        if ANode.Count = 1 then
          CheckConstructorCall(ANode[0]);
      end;
    nkAssign:
      begin
        CheckSelfAssignment(ANode);
        if ANode.Count = 2 then
          CheckConstructorCall(ANode[1]);
      end;
    nkCall:
      CheckCall(ANode);
    nkExcept:
      CheckHandlers(ANode);
    nkFinally:
      for I := 0 to ANode.Count - 1 do
        CheckRaiseInFinally(ANode[I]);
    nkRoutine:
      begin
        FRawInstance := FRawInstance or Mentions(ANode, 'NewInstance');
        CheckAccessor(ANode);
      end;
    nkWith:
      Inc(FWithDepth);
  end;
  for I := 0 to ANode.Count - 1 do
    Visit(ANode[I]);
  if ANode.Kind = nkWith then
    Dec(FWithDepth);
  FRawInstance := Raw;
end;

procedure CheckBugs(ARoot: TNode; AResolver: TResolver; const ALookup: TSymbolLookup; const AReport: TBugReport);
var
  Rules: TBugRules;
begin
  Rules := TBugRules.Create;
  try
    Rules.FResolver := AResolver;
    Rules.FLookup := ALookup;
    Rules.FReport := AReport;
    Rules.FAccessors := TDictionary<string, TAccessor>.Create;
    try
      Rules.CollectAccessors(ARoot);
      Rules.Visit(ARoot);
    finally
      Rules.FAccessors.Free;
    end;
  finally
    Rules.Free;
  end;
end;

end.
