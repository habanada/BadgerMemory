{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// The syntax tree. One node class with a kind; names and operators are the node's Name.
unit BadgerMemory.Ast;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections;

type
  TNodeKind = (
    // Compilation units
    nkUnit, nkProgram, nkPackage, nkLibrary, nkFragment,
    nkInterfaceSection, nkImplementationSection, nkInitialization, nkFinalization,
    nkUses, nkUsedUnit,
    // Declarations
    nkTypeSection, nkTypeDecl, nkConstSection, nkConstDecl, nkResourceStrings, nkVarSection, nkThreadVarSection,
    nkVarDecl, nkLabelSection, nkExports, nkAttribute, nkRoutine, nkParams, nkParam, nkResult, nkDirective,
    nkVisibility, nkField, nkProperty, nkSpecifier, nkResolution, nkVariantPart, nkVariantBranch,
    // Types
    nkClassType, nkRecordType, nkInterfaceType, nkDispinterfaceType, nkObjectType, nkHelperType, nkEnumType,
    nkEnumElement, nkSetType, nkArrayType, nkOpenArrayOfConst, nkPointerType, nkFileType, nkClassOfType,
    nkProcType, nkSubrangeType, nkStringType, nkTypeName, nkTypeAlias, nkAncestors, nkGenericParams,
    nkGenericParam, nkConstraint, nkGuid,
    // Statements
    nkBlock, nkAsmBlock, nkAssign, nkExpressionStatement, nkIf, nkCase, nkCaseBranch, nkElse, nkFor, nkForIn,
    nkWhile, nkRepeat, nkWith, nkTry, nkExcept, nkHandler, nkFinally, nkRaise, nkGoto, nkLabel, nkInlineVar,
    nkInlineConst,
    // Expressions
    nkIdentifier, nkNumber, nkString, nkNil, nkBinary, nkUnary, nkMember, nkCall, nkIndex, nkDeref, nkAddressOf,
    nkSet, nkRange, nkAnonymousMethod, nkInherited, nkConditional, nkGeneric, nkFormatArg, nkNamedArg,
    nkAggregate, nkFieldValue, nkParen);

  TNode = class
  private
    FChildren: TList<TNode>;
    function GetCount: Integer;
    function GetChild(AIndex: Integer): TNode;
  public
    Kind: TNodeKind;
    Name: string;
    // Position of the name or keyword that stands for the node.
    Line, Col: Integer;
    // Extent of the whole construct.
    StartLine, StartCol, EndLine, EndCol: Integer;
    FileIndex: Integer;
    constructor Create(AKind: TNodeKind; const AName: string = '');
    destructor Destroy; override;
    function Add(AChild: TNode): TNode;
    function Extract(AIndex: Integer): TNode;
    function Find(AKind: TNodeKind): TNode;
    function Has(AKind: TNodeKind): Boolean;
    function HasDirective(const AName: string): Boolean;
    property Count: Integer read GetCount;
    property Children[AIndex: Integer]: TNode read GetChild; default;
  end;

// Readable form of a tree, one node per line.
function DumpTree(ANode: TNode): string;
// Source-like text of an expression or type node.
function NodeText(ANode: TNode): string;

implementation

uses
  System.TypInfo;

constructor TNode.Create(AKind: TNodeKind; const AName: string);
begin
  inherited Create;
  Kind := AKind;
  Name := AName;
end;

destructor TNode.Destroy;
var
  I: Integer;
begin
  if FChildren <> nil then
  begin
    for I := 0 to FChildren.Count - 1 do
      FChildren[I].Free;
    FChildren.Free;
  end;
  inherited;
end;

function TNode.Add(AChild: TNode): TNode;
begin
  Result := AChild;
  if AChild = nil then
    Exit;
  if FChildren = nil then
    FChildren := TList<TNode>.Create;
  FChildren.Add(AChild);
end;

function TNode.Extract(AIndex: Integer): TNode;
begin
  Result := FChildren[AIndex];
  FChildren.Delete(AIndex);
end;

function TNode.GetCount: Integer;
begin
  if FChildren = nil then
    Result := 0
  else
    Result := FChildren.Count;
end;

function TNode.GetChild(AIndex: Integer): TNode;
begin
  Result := FChildren[AIndex];
end;

function TNode.Find(AKind: TNodeKind): TNode;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do
    if FChildren[I].Kind = AKind then
      Exit(FChildren[I]);
  Result := nil;
end;

function TNode.Has(AKind: TNodeKind): Boolean;
begin
  Result := Find(AKind) <> nil;
end;

function TNode.HasDirective(const AName: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do
    if (FChildren[I].Kind = nkDirective) and SameText(FChildren[I].Name, AName) then
      Exit(True);
  Result := False;
end;

procedure DumpNode(ANode: TNode; AIndent: Integer; AText: TStringBuilder);
var
  I: Integer;
begin
  AText.Append(' ', AIndent * 2).Append(Copy(GetEnumName(TypeInfo(TNodeKind), Ord(ANode.Kind)), 3, MaxInt));
  if ANode.Name <> '' then
    AText.Append(' ').Append(ANode.Name);
  AText.AppendLine;
  for I := 0 to ANode.Count - 1 do
    DumpNode(ANode[I], AIndent + 1, AText);
end;

function DumpTree(ANode: TNode): string;
var
  Text: TStringBuilder;
begin
  Text := TStringBuilder.Create;
  try
    DumpNode(ANode, 0, Text);
    Result := Text.ToString;
  finally
    Text.Free;
  end;
end;

function Joined(ANode: TNode; AFirst: Integer): string;
var
  I: Integer;
begin
  Result := '';
  for I := AFirst to ANode.Count - 1 do
  begin
    if I > AFirst then
      Result := Result + ', ';
    Result := Result + NodeText(ANode[I]);
  end;
end;

function NodeText(ANode: TNode): string;
begin
  if ANode = nil then
    Exit('');
  case ANode.Kind of
    nkBinary:
      Result := NodeText(ANode[0]) + ' ' + ANode.Name + ' ' + NodeText(ANode[1]);
    nkUnary:
      if ANode.Name = 'not' then
        Result := 'not ' + NodeText(ANode[0])
      else
        Result := ANode.Name + NodeText(ANode[0]);
    nkMember:
      Result := NodeText(ANode[0]) + '.' + ANode.Name;
    nkCall:
      Result := NodeText(ANode[0]) + '(' + Joined(ANode, 1) + ')';
    nkIndex:
      Result := NodeText(ANode[0]) + '[' + Joined(ANode, 1) + ']';
    nkDeref:
      Result := NodeText(ANode[0]) + '^';
    nkAddressOf:
      Result := '@' + NodeText(ANode[0]);
    nkSet:
      Result := '[' + Joined(ANode, 0) + ']';
    nkRange:
      Result := NodeText(ANode[0]) + '..' + NodeText(ANode[1]);
    nkParen:
      Result := '(' + NodeText(ANode[0]) + ')';
    nkAggregate:
      Result := '(' + Joined(ANode, 0) + ')';
    nkConditional:
      Result := 'if ' + NodeText(ANode[0]) + ' then ' + NodeText(ANode[1]) + ' else ' + NodeText(ANode[2]);
    nkGeneric:
      Result := NodeText(ANode[0]) + '<' + Joined(ANode, 1) + '>';
    nkInherited:
      if ANode.Count > 0 then
        Result := 'inherited ' + NodeText(ANode[0])
      else
        Result := 'inherited';
    nkAnonymousMethod:
      Result := 'procedure';
    nkTypeName:
      if ANode.Count > 0 then
        Result := ANode.Name + '<' + Joined(ANode, 0) + '>'
      else
        Result := ANode.Name;
    nkArrayType:
      if ANode.Count > 1 then
        Result := 'array[' + Joined(ANode, 1) + '] of ' + NodeText(ANode[0])
      else if ANode.Count = 1 then
        Result := 'array of ' + NodeText(ANode[0])
      else
        Result := 'array';
    nkOpenArrayOfConst:
      Result := 'array of const';
    nkSetType:
      Result := 'set of ' + NodeText(ANode[0]);
    nkPointerType:
      Result := '^' + NodeText(ANode[0]);
    nkClassOfType:
      Result := 'class of ' + NodeText(ANode[0]);
    nkFileType:
      Result := 'file';
    nkSubrangeType:
      Result := NodeText(ANode[0]);
    nkStringType:
      if ANode.Count > 0 then
        Result := ANode.Name + '[' + NodeText(ANode[0]) + ']'
      else
        Result := ANode.Name;
    nkEnumType:
      Result := '(' + Joined(ANode, 0) + ')';
    nkEnumElement:
      Result := ANode.Name;
    nkProcType:
      Result := ANode.Name;
    nkRecordType:
      Result := 'record';
    nkClassType:
      Result := 'class';
  else
    Result := ANode.Name;
  end;
end;

end.
