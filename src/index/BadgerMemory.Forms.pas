{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Connects the names of a form file with their declarations: components with fields, event properties with methods
// and classes with types. Reports event handlers that loading the form would not find.
unit BadgerMemory.Forms;

interface

uses
  System.SysUtils, System.Generics.Collections, BadgerMemory.Model, BadgerMemory.Workspace, BadgerMemory.Resolver,
  BadgerMemory.Dfm;

type
  TFormProblem = record
    Line, Col, Len: Integer;     // in the form file
    Warning: Boolean;
    Message: string;
  end;

  TFormAnalysis = record
    Names: TArray<TOccurrence>;  // positions in the form file
    Problems: TArray<TFormProblem>;
    ClassSymbol: TSymbol;        // the class of the form; nil if the unit does not declare it
    Binary: Boolean;
  end;

// The names stay valid as long as the unit models of the workspace.
function AnalyzeForm(AWorkspace: TWorkspace; AResolver: TResolver; const AFormFile: string): TFormAnalysis;

implementation

uses
  System.Classes;

type
  TFormLinker = class
  private
    FWorkspace: TWorkspace;
    FResolver: TResolver;
    FModel: TUnitModel;
    FForm: TFormFile;
    FNames: TList<TOccurrence>;
    FProblems: TList<TFormProblem>;
    FClass: TSymbol;
    FChain: TArray<TSymbol>;
    // Every ancestor of the form class has a known declaration.
    FComplete: Boolean;
    function Member(const AChain: TArray<TSymbol>; const AName: string): TSymbol;
    function ChainOf(AType: TSymbol): TArray<TSymbol>;
    function TypeOf(ASymbol: TSymbol): TSymbol;
    function GlobalNamed(AModel: TUnitModel; const AName: string): TSymbol;
    function Referenced(const AName: string): TSymbol;
    procedure Add(ALine, ACol: Integer; const AName: string; ASymbol: TSymbol; AWrite: Boolean = False);
    procedure Problem(const AProperty: TFormProperty; AWarning: Boolean; const AMessage: string);
    procedure Link(AObject: TFormObject);
    procedure LinkProperty(AObject: TFormObject; AType: TSymbol; const AProperty: TFormProperty);
  end;

function TFormLinker.ChainOf(AType: TSymbol): TArray<TSymbol>;
begin
  if AType = nil then
    Exit(nil);
  Result := [AType] + FResolver.Ancestors(AType);
end;

function TFormLinker.Member(const AChain: TArray<TSymbol>; const AName: string): TSymbol;
begin
  for var Item in AChain do
  begin
    Result := Item.FindMember(AName);
    if Result <> nil then
      Exit;
  end;
  Result := nil;
end;

// The declared class of a field or property.
function TFormLinker.TypeOf(ASymbol: TSymbol): TSymbol;
begin
  Result := nil;
  if ASymbol = nil then
    Exit;
  var Value := FResolver.TypeOfSymbol(ASymbol, nil);
  if Value <> nil then
    Result := Value.Symbol;
end;

function TFormLinker.GlobalNamed(AModel: TUnitModel; const AName: string): TSymbol;
begin
  for var Item in AModel.Symbols do
    if (Item.Kind = skVar) and (Item.Parent = AModel.UnitSymbol) and SameText(Item.Name, AName) then
      Exit(Item);
  Result := nil;
end;

// "pmMain", or "DataModule1.Source" for a component of another module.
function TFormLinker.Referenced(const AName: string): TSymbol;
begin
  var Dot := Pos('.', AName);
  if Dot = 0 then
  begin
    if FForm.Find(AName) = nil then
      Exit(nil);
    Exit(Member(FChain, AName));
  end;
  Result := nil;
  var Module := Copy(AName, 1, Dot - 1);
  for var UnitName in FModel.UsesInterface + FModel.UsesImplementation do
  begin
    var Other := FWorkspace.ModelOfUnit(UnitName);
    if Other = nil then
      Continue;
    var Variable := GlobalNamed(Other, Module);
    if Variable <> nil then
      Exit(Member(ChainOf(TypeOf(Variable)), Copy(AName, Dot + 1)));
  end;
end;

procedure TFormLinker.Add(ALine, ACol: Integer; const AName: string; ASymbol: TSymbol; AWrite: Boolean);
var
  Found: TOccurrence;
begin
  if ASymbol = nil then
    Exit;
  Found := Default(TOccurrence);
  Found.Line := ALine;
  Found.Col := ACol;
  Found.Len := Length(AName);
  Found.Symbol := ASymbol;
  if FClass <> nil then
    Found.Container := FClass
  else
    Found.Container := FModel.UnitSymbol;
  Found.IsWrite := AWrite;
  FNames.Add(Found);
end;

procedure TFormLinker.Problem(const AProperty: TFormProperty; AWarning: Boolean; const AMessage: string);
var
  Found: TFormProblem;
begin
  Found.Line := AProperty.ValueLine;
  Found.Col := AProperty.ValueCol;
  Found.Len := Length(AProperty.Value);
  Found.Warning := AWarning;
  Found.Message := AMessage;
  FProblems.Add(Found);
end;

procedure TFormLinker.LinkProperty(AObject: TFormObject; AType: TSymbol; const AProperty: TFormProperty);
var
  Current, Declared: TSymbol;
  Parts: TArray<string>;
  Offset: Integer;
begin
  // The segments of "Font.Style", as far as they are known.
  Parts := AProperty.Name.Split(['.']);
  Current := AType;
  Declared := nil;
  Offset := 0;
  for var Part in Parts do
  begin
    Declared := Member(ChainOf(Current), Part);
    if Declared = nil then
      Break;
    Add(AProperty.Line, AProperty.Col + Offset, Part, Declared, True);
    Inc(Offset, Length(Part) + 1);
    Current := TypeOf(Declared);
  end;

  if AProperty.Value = '' then
    Exit;
  var Last := Parts[High(Parts)];
  var IsEvent: Boolean;
  if Declared <> nil then
  begin
    var Value := FResolver.TypeOfSymbol(Declared, nil);
    IsEvent := (Value <> nil) and (Value.Kind = vtProc);
  end
  else
    IsEvent := (Length(Last) > 2) and (Last.StartsWith('On') and CharInSet(Last[3], ['A'..'Z']));
  if not IsEvent then
  begin
    Add(AProperty.ValueLine, AProperty.ValueCol, AProperty.Value, Referenced(AProperty.Value));
    Exit;
  end;

  if FClass = nil then
    Exit;
  var Handler := Member(FChain, AProperty.Value);
  if (Handler <> nil) and Handler.IsRoutine then
  begin
    Add(AProperty.ValueLine, AProperty.ValueCol, AProperty.Value, Handler);
    if Handler.Visibility in [visPrivate, visStrictPrivate, visProtected, visStrictProtected] then
      Problem(AProperty, True, Format('%s is not published: loading the form does not find it', [AProperty.Value]));
  end
  else if Handler <> nil then
    Add(AProperty.ValueLine, AProperty.ValueCol, AProperty.Value, Handler)
  else if FComplete and (Pos('.', AProperty.Value) = 0) then
  begin
    var Owner := AObject.Name;
    if Owner = '' then
      Owner := AObject.ClassName_;
    Problem(AProperty, False, Format('%s of %s names the method %s, which %s does not declare',
      [AProperty.Name, Owner, AProperty.Value, FClass.Name]));
  end;
end;

procedure TFormLinker.Link(AObject: TFormObject);
var
  Field, ObjectType: TSymbol;
begin
  Field := nil;
  if AObject.Parent = nil then
  begin
    ObjectType := FClass;
    Add(AObject.ClassLine, AObject.ClassCol, AObject.ClassName_, FClass);
    if AObject.Name <> '' then
      Add(AObject.Line, AObject.Col, AObject.Name, GlobalNamed(FModel, AObject.Name));
  end
  else
  begin
    if AObject.Name <> '' then
    begin
      Field := Member(FChain, AObject.Name);
      Add(AObject.Line, AObject.Col, AObject.Name, Field);
    end;
    ObjectType := FResolver.TypeNamed(FModel, AObject.ClassName_);
    if ObjectType = nil then
      ObjectType := TypeOf(Field);
    Add(AObject.ClassLine, AObject.ClassCol, AObject.ClassName_, ObjectType);
  end;
  for var Item in AObject.Properties do
    LinkProperty(AObject, ObjectType, Item);
end;

function AnalyzeForm(AWorkspace: TWorkspace; AResolver: TResolver; const AFormFile: string): TFormAnalysis;
var
  Linker: TFormLinker;
  UnitFile: string;
begin
  Result := Default(TFormAnalysis);
  UnitFile := UnitFileOfForm(AFormFile);
  if UnitFile = '' then
    Exit;
  var Model := AWorkspace.ModelOfFile(UnitFile);
  if Model = nil then
    Exit;
  Linker := TFormLinker.Create;
  try
    Linker.FWorkspace := AWorkspace;
    Linker.FResolver := AResolver;
    Linker.FModel := Model;
    Linker.FNames := TList<TOccurrence>.Create;
    Linker.FProblems := TList<TFormProblem>.Create;
    Linker.FForm := nil;
    try
      try
        // An open editor buffer counts, not the file on disk.
        var Text: string;
        if AWorkspace.HasOverlay(AFormFile) then
          Text := AWorkspace.TextOf(AFormFile)
        else
          Text := ReadFormText(AFormFile, Result.Binary);
        Linker.FForm := ParseForm(Text);
      except
        on E: EStreamError do
          Exit;
      end;
      if Linker.FForm.Root = nil then
        Exit;
      // The resolver looks names up from the unit of the form.
      var Context := Default(TContext);
      Context.Model := Model;
      AResolver.TypeOfExpression(Context, nil);
      for var Item in Model.Symbols do
        if (Item.Kind = skClass) and SameText(Item.Name, Linker.FForm.Root.ClassName_) then
        begin
          Linker.FClass := Item;
          Break;
        end;
      Linker.FChain := Linker.ChainOf(Linker.FClass);
      if Linker.FChain <> nil then
      begin
        var Last := Linker.FChain[High(Linker.FChain)];
        Linker.FComplete := (Last.Ancestors = nil) or (Last.Ancestors.Count = 0);
      end;
      for var Item in Linker.FForm.Objects do
        Linker.Link(Item);
      Result.ClassSymbol := Linker.FClass;
      Result.Problems := Linker.FProblems.ToArray;
      // The positions of a converted binary form are not those of the file.
      if not Result.Binary then
        Result.Names := Linker.FNames.ToArray;
    finally
      Linker.FForm.Free;
    end;
  finally
    Linker.FProblems.Free;
    Linker.FNames.Free;
    Linker.Free;
  end;
end;

end.
